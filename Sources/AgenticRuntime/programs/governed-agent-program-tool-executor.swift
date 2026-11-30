import Agentic
import AgenticIntents
import Foundation
import Path
import Primitives
import Workspace

public enum ProgramToolGovernanceError:
    Error,
    Sendable,
    LocalizedError
{
    case needs_human_review(ToolIdentifier)
    case denied(ToolIdentifier)
    case skipped(ToolIdentifier)
    case stale_approval(ToolIdentifier)

    public var errorDescription: String? {
        switch self {
        case .needs_human_review(let identifier):
            return "Program tool '\(identifier.rawValue)' requires human review before execution."

        case .denied(let identifier):
            return "Program tool '\(identifier.rawValue)' was denied by execution policy or approval."

        case .skipped(let identifier):
            return "Program tool '\(identifier.rawValue)' was skipped by approval handling."

        case .stale_approval(let identifier):
            return "Program tool '\(identifier.rawValue)' changed since approval was requested; the stale approval was not executed."
        }
    }
}

/// Whose reach a program's tool calls have. Every construction states it, so no program
/// ever gets more than it was meant to by a missing value.
public enum ProgramToolScope: Sendable {
    /// A program an agent runs (the model invoked it): only the tools in the agent's
    /// `available` set, read live at each call.
    case agent(any AgentCapabilityObserving)
    /// A program the person runs (the host, `agentic loa run`): anything installed.
    case host

    /// Refuses a tool outside the scope with `ProgramContextError.toolNotAvailable`.
    func check(_ identifier: ToolIdentifier) async throws {
        guard case .agent(let capabilities) = self else { return }
        guard await capabilities.snapshot().available.tools.contains(identifier) else {
            throw ProgramContextError.toolNotAvailable(identifier)
        }
    }
}

/// Bridges an authored Program tool request into AgenticExecution's
/// canonical governed invocation path.
///
/// The Program identifies the semantic operation it needs. It does not receive
/// authority to execute that operation directly. Runtime owns Program approval,
/// suspension, and resume semantics while ToolExecutor owns review and canonical
/// mechanical execution.
public struct GovernedProgramToolExecutor:
    GovernedToolExecuting,
    Sendable
{
    public let scope: ProgramToolScope
    public let tools: ToolExecutor
    public let context: CapabilityContext
    public let approvalHandler: (any ToolApprovalHandler)?
    /// Roots added with ask access: a call refused there ends the program call with
    /// `AccessAsked`, so the run asks the operator, as for a native call.
    public let askRoots: Set<PathAccessRootIdentifier>

    public init(
        scope: ProgramToolScope,
        registry: ToolRegistry,
        policy: ToolExecutionPolicy,
        recovery: Recovery.Policy? = nil,
        context: CapabilityContext = .init(),
        approvalHandler: (any ToolApprovalHandler)? = nil,
        askRoots: Set<PathAccessRootIdentifier> = []
    ) {
        self.init(
            scope: scope,
            tools: ToolExecutor(
                registry: registry,
                policy: policy,
                recovery: recovery
            ),
            context: context,
            approvalHandler: approvalHandler,
            askRoots: askRoots
        )
    }

    public init(
        scope: ProgramToolScope,
        tools: ToolExecutor,
        context: CapabilityContext = .init(),
        approvalHandler: (any ToolApprovalHandler)? = nil,
        askRoots: Set<PathAccessRootIdentifier> = []
    ) {
        self.scope = scope
        self.tools = tools
        self.context = context
        self.approvalHandler = approvalHandler
        self.askRoots = askRoots
    }

    /// Runs a governed invocation; a refusal on an ask root becomes `AccessAsked`.
    private func invoke(
        _ run: () async throws -> ToolInvocation.Result
    ) async throws -> ToolInvocation.Result {
        do {
            return try await run()
        } catch {
            if let request = AccessAsked.request(for: error, askRoots: askRoots, workspace: context.workspace) {
                throw AccessAsked(request: request)
            }
            throw error
        }
    }

    public func execute(
        _ identifier: ToolIdentifier,
        input: JSONValue
    ) async throws -> ToolExecution.Result {
        try await execute(
            identifier,
            input: input,
            deferrable: false
        )
    }

    /// A deferrable call the approval handler defers is stored as an intent, when the
    /// host installed an `Intents.Manager` and the call prepares an operation, and thrown
    /// as `ProgramToolDeferral`. Otherwise a deferral suspends the program like a pending
    /// approval, so it never lets a call skip review.
    public func execute(
        _ identifier: ToolIdentifier,
        input: JSONValue,
        deferrable: Bool
    ) async throws -> ToolExecution.Result {
        // Before review, so nothing outside the scope is ever previewed, approved or
        // stored as an intent.
        try await scope.check(identifier)
        let invocation = ToolInvocation(
            id: "program-\(UUID().uuidString)",
            tool: identifier,
            arguments: input
        )
        guard deferrable, let approvalHandler else {
            let invocationResult = try await invoke {
                try await tools.invoke(
                    invocation,
                    context: context,
                    approvalHandler: approvalHandler
                )
            }

            return try resolve(
                invocationResult,
                identifier: identifier,
                source: "agent_program"
            )
        }

        // Review first without a handler, so the decision is ours to see: the tool
        // executor folds a deferral into an unresolved review.
        let reviewed = try await invoke {
            try await tools.invoke(
                invocation,
                context: context,
                approvalHandler: nil
            )
        }
        guard case .interrupted(.human_review) = reviewed.outcome else {
            return try resolve(
                reviewed,
                identifier: identifier,
                source: "agent_program"
            )
        }
        let decision = try await approvalHandler.decide(
            on: reviewed.review
        )
        if case .deferred = decision,
           let intent = try await deferForReview(reviewed.review)
        {
            throw ProgramToolDeferral(
                tool: identifier,
                intent: intent.id.raw
            )
        }

        let decided = try await invoke {
            try await tools.invoke(
                reviewed.review,
                context: context,
                approvalHandler: ProgramResolvedApprovalHandler(
                    decision: decision
                )
            )
        }

        return try resolve(
            decided,
            identifier: identifier,
            source: "agent_program"
        )
    }

    /// Stores the reviewed call as an intent; nil without an intent manager or a prepared
    /// operation, and the caller then suspends instead.
    private func deferForReview(
        _ review: ToolInvocation.Review
    ) async throws -> Intents.Intent? {
        guard let manager = try? context.require(Intents.Manager.self),
              let operation = review.preparedOperation
        else {
            return nil
        }

        return try await manager.create(
            .init(
                sessionID: (try? context.require(Intents.Scope.self))?.sessionID,
                invocation: .init(
                    review: review,
                    operation: operation
                ),
                metadata: [
                    "source": "agent_program",
                ]
            )
        )
    }

    public func resume(
        pendingApproval: PendingApproval,
        decision: ApprovalDecision
    ) async throws -> ToolExecution.Result {
        let identifier = ToolIdentifier(pendingApproval.functionCall.name)

        switch decision {
        case .denied:
            throw ProgramToolGovernanceError.denied(
                identifier
            )

        case .skipped:
            throw ProgramToolGovernanceError.skipped(
                identifier
            )

        case .needs_human,
             .deferred:
            // Programs can't continue without a step's result yet, so a
            // deferral suspends them like a pending approval.
            throw ProgramSuspensionSignal(
                suspension: .approval(
                    pendingApproval,
                    metadata: [
                        "source": "agent_program",
                    ]
                )
            )

        case .approved:
            // Availability may have changed while the approval waited.
            try await scope.check(identifier)
            let invocation = ToolInvocation(
                id: pendingApproval.functionCall.id,
                tool: ToolIdentifier(pendingApproval.functionCall.name),
                arguments: pendingApproval.functionCall.input
            )
            let requirement = tools.policy.evaluate(pendingApproval.preflight)
            guard requirement == pendingApproval.requirement else {
                throw ProgramToolGovernanceError.stale_approval(identifier)
            }
            let freshReview = ToolInvocation.Review(
                invocation: invocation,
                preflight: pendingApproval.preflight,
                requirement: pendingApproval.requirement,
                preparedOperation: pendingApproval.preparedOperation
            )

            let invocationResult = try await invoke {
                try await tools.invoke(
                    freshReview,
                    context: context,
                    approvalHandler: ProgramResolvedApprovalHandler(
                        decision: .approved
                    )
                )
            }

            return try resolve(
                invocationResult,
                identifier: identifier,
                source: "agent_program"
            )
        }
    }

    private func resolve(
        _ invocation: ToolInvocation.Result,
        identifier: ToolIdentifier,
        source: String
    ) throws -> ToolExecution.Result {
        switch invocation.outcome {
        case .executed(let execution):
            guard !execution.result.isError else {
                throw ProgramToolFailure(
                    tool: identifier,
                    result: execution.result,
                    recovery: execution.recovery
                )
            }

            return execution

        case .interrupted(.human_review):
            throw ProgramSuspensionSignal(
                suspension: .approval(
                    PendingApproval(
                        functionCall: FunctionCall(
                            id: invocation.review.invocation.id,
                            name: invocation.review.invocation.tool.rawValue,
                            input: invocation.review.invocation.arguments
                        ),
                        preflight: invocation.review.preflight,
                        requirement: invocation.review.requirement,
                        preparedOperation: invocation.review.preparedOperation
                    ),
                    metadata: [
                        "source": source,
                    ]
                )
            )

        case .denied:
            throw ProgramToolGovernanceError.denied(
                identifier
            )

        case .skipped:
            throw ProgramToolGovernanceError.skipped(
                identifier
            )
        }
    }
}

private struct ProgramResolvedApprovalHandler:
    ToolApprovalHandler,
    Sendable
{
    let decision: ApprovalDecision

    func decide(
        on _: ToolPreflight,
        requirement _: ApprovalRequirement
    ) async throws -> ApprovalDecision {
        decision
    }
}
