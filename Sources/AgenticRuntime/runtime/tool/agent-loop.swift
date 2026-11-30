import Agentic
import AgenticContextWindow
import Surface
import Workspace
import Foundation

internal struct AgentLoop: Sendable {
    let model: RuntimeServices.Model
    let configuration: AgentExecutor.Configuration
    let tooling: RuntimeServices.Tooling
    let inventory: CapabilityInventory
    let delegation: AgentDelegation?

    var capabilityState: AgentCapabilityState {
        inventory.state
    }
    let runControl: Run.Control
    let extensions: [any AgentHarnessExtension]
    let recording: RuntimeServices.Recording
    let contextAllocator: ContextWindow.Allocator?
    let contextServices: ContextWindow.Services?
    let flow: Flow
    let served = ServedRoute()

    init(
        model: RuntimeServices.Model,
        configuration: AgentExecutor.Configuration = .default,
        tooling: RuntimeServices.Tooling = .init(),
        inventory: CapabilityInventory,
        delegation: AgentDelegation? = nil,
        runControl: Run.Control = .init(),
        extensions: [any AgentHarnessExtension] = [],
        recording: RuntimeServices.Recording = .init(),
        contextAllocator: ContextWindow.Allocator? = nil,
        contextServices: ContextWindow.Services? = nil,
        flow: Flow = .conversational
    ) {
        self.model = model
        self.configuration = configuration
        self.tooling = tooling
        self.inventory = inventory
        self.delegation = delegation
        self.runControl = runControl
        self.extensions = extensions
        self.recording = recording
        self.contextAllocator = contextAllocator
        self.contextServices = contextServices
        self.flow = flow
    }

    func currentTools() async -> ToolRegistry {
        await inventory.tools()
    }

    /// The dispatcher reuses the run's state, installed executable bindings,
    /// Tool governance, model route, and registered inference adapters.
    func modelDispatcher(
        sessionID: String,
        journal: AgentModelToolInvocationJournal? = nil
    ) async -> CapabilityDispatcher {
        let inferenceExecutor = InferenceExecutor(
            modelInvoker: model.invoker,
            adapters: await inventory.adapters(),
            // A realization that names no adapter gets structured output
            // that runs on any model.
            defaultAdapterIdentifier: .json
        )
        let capabilityContext = await makeCapabilityContext()
        let programTools = GovernedProgramToolExecutor(
            scope: .agent(capabilityState),
            registry: await inventory.tools(),
            policy: configuration.toolExecutionPolicy,
            recovery: configuration.recovery,
            context: capabilityContext,
            approvalHandler: tooling.approvalHandler,
            askRoots: tooling.askRoots
        )
        return CapabilityDispatcher(
            inventory: inventory,
            services: RuntimeServices(
                model: model,
                tooling: tooling,
                recording: recording,
                program: .init(
                    inference: inferenceExecutor,
                    tools: programTools,
                    capability: capabilityContext
                )
            ),
            delegation: delegation,
            parentSessionID: sessionID,
            configuration: configuration,
            observationHandler: { observation in
                try? await self.record(.tool_observation(observation))
            },
            resolutionObserver: { invocation in
                await journal?.append(invocation)
            }
        )
    }

    func run(
        _ request: AgentRequest,
        sessionID: String = UUID().uuidString
    ) async throws -> AgentExecutor.Result {
        var checkpoint = AgentExecutor.Checkpoint(
            id: sessionID,
            request: request,
            state: .init(
                iteration: 0,
                messages: request.messages
            ),
            runLimits: configuration.runLimits,
            contextMode: configuration.contextMode,
            contextPolicy: configuration.contextPolicy,
            capabilities: await inventory.snapshot()
        )

        try begin_invocation(
            .init(
                id: AgentExecutionInvocation.root_id(session_id: sessionID),
                parent_id: nil, kind: .agent,
                started_at: checkpoint.startedAt
            ), to: &checkpoint
        )

        try await recordMessages(
            request.messages
        )

        try await saveCheckpoint(
            &checkpoint
        )

        return try await runLoop(
            from: checkpoint
        )
    }

    func resume(
        _ checkpoint: AgentExecutor.Checkpoint
    ) async throws -> AgentExecutor.Result {
        try await runLoop(
            from: checkpoint
        )
    }

    func resume(
        _ checkpoint: AgentExecutor.Checkpoint,
        userInput: String,
        metadata: [String: String] = [:]
    ) async throws -> AgentExecutor.Result {
        try await resumeWithUserInput(
            checkpoint,
            userInput: userInput,
            metadata: metadata
        )
    }

    func resume(
        _ checkpoint: AgentExecutor.Checkpoint,
        answer: SurfaceAnswer,
        metadata: [String: String] = [:]
    ) async throws -> AgentExecutor.Result {
        try await resumeWithUserInput(
            checkpoint,
            reply: .answer(
                answer
            ),
            metadata: metadata
        )
    }

    func resume(
        _ checkpoint: AgentExecutor.Checkpoint,
        reply: UserInputReply,
        metadata: [String: String] = [:]
    ) async throws -> AgentExecutor.Result {
        try await resumeWithUserInput(
            checkpoint,
            reply: reply,
            metadata: metadata
        )
    }

    func resume(
        _ checkpoint: AgentExecutor.Checkpoint,
        workspaceAccessResolution: WorkspaceAccessResolution,
        metadata: [String: String] = [:]
    ) async throws -> AgentExecutor.Result {
        try await resumeWithWorkspaceAccess(
            checkpoint,
            resolution: workspaceAccessResolution,
            metadata: metadata
        )
    }

    func resume(
        _ checkpoint: AgentExecutor.Checkpoint,
        runLimitResolution: AgentRunLimitResolution,
        metadata: [String: String] = [:]
    ) async throws -> AgentExecutor.Result {
        try await resumeFromRunLimit(
            checkpoint,
            resolution: runLimitResolution,
            metadata: metadata
        )
    }

    func resume(
        _ checkpoint: AgentExecutor.Checkpoint,
        interaction response: Run.Interaction.Response
    ) async throws -> AgentExecutor.Result {
        guard checkpoint.id == response.sessionID else {
            throw Run.Interaction.Error.sessionMismatch(
                expected: checkpoint.id,
                received: response.sessionID
            )
        }

        guard let suspension = checkpoint.resolvedSuspension else {
            throw Run.Interaction.Error.noCurrentSuspension(
                sessionID: checkpoint.id
            )
        }

        guard suspension.id == response.requestID else {
            throw Run.Interaction.Error.requestMismatch(
                expected: suspension.id,
                received: response.requestID
            )
        }

        let expectedKind = suspension.reason.interactionKind

        guard expectedKind == response.kind else {
            throw Run.Interaction.Error.resolutionMismatch(
                expected: expectedKind,
                received: response.kind
            )
        }

        if suspension.metadata["delegated_child_session_id"] != nil {
            return try await resumeDelegatedChild(
                checkpoint,
                interaction: response
            )
        }

        switch response.resolution {
        case .approval(let decision):
            return try await resumeApproval(
                checkpoint,
                decision: decision,
                metadata: response.metadata
            )

        case .user_input(let reply):
            return try await resumeWithUserInput(
                checkpoint,
                reply: reply,
                metadata: response.metadata
            )

        case .workspace_access(let resolution):
            return try await resumeWithWorkspaceAccess(
                checkpoint,
                resolution: resolution,
                metadata: response.metadata
            )

        case .run_limit(let resolution):
            return try await resumeFromRunLimit(
                checkpoint,
                resolution: resolution,
                metadata: response.metadata
            )
        }
    }
}

extension AgentLoop {
    struct ToolDenialPayload: Encodable, Sendable {
        let kind: String
        let callID: String
        let toolName: String
        let requirement: String
        let summary: String
        /// The preflight's warnings, often why it was denied and how to proceed.
        let warnings: [String]?
    }

    struct ToolSkipPayload: Encodable, Sendable {
        let kind: String
        let callID: String
        let toolName: String
        let summary: String
    }

    struct UserInputResumePayload: Encodable, Sendable {
        let kind: String
        let prompt: String
        let reply: UserInputReply
        let metadata: [String: String]
    }

    struct WorkspaceAccessResumePayload: Encodable, Sendable {
        let kind: String
        let resolution: WorkspaceAccessResolution
        let metadata: [String: String]
    }

    enum ToolProcessingOutcome {
        case continueLoop(AgentExecutor.Checkpoint)
        case result(AgentExecutor.Result)
    }
}
