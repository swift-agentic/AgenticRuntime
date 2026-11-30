import Agentic
import Primitives

/// A semantic Runtime invocation, independent of provider tool-call transport.
/// Each case retains its native execution contract and result type.
public enum CapabilityInvocation: Sendable {
    case tool(FunctionCall)
    case program(
        identifier: ProgramIdentifier,
        input: JSONValue,
        realization: JSONValue?
    )
    case inference(
        identifier: InferenceIdentifier,
        input: JSONValue,
        realization: InferenceRealizationConfiguration?
    )
    case agent(
        identifier: AgentIdentifier,
        request: AgentRequest,
        sessionID: String
    )

    public enum Outcome: Sendable {
        case tool(FunctionCall.Response)
        case program(ProgramExecutionRecord)
        case inference(InferenceInvocation.Response)
        case agent(AgentExecutor.Result)
    }

    public var reference: CapabilityReference {
        switch self {
        case .tool(let call):
            return .tool(ToolIdentifier(call.name))
        case .program(let identifier, _, _):
            return .program(identifier)
        case .inference(let identifier, _, _):
            return .inference(identifier)
        case .agent(let identifier, _, _):
            return .agent(identifier)
        }
    }
}

/// Only the trusted Runtime caller constructs an invocation origin; model
/// arguments never select their own authorization origin.
public enum CapabilityInvocationOrigin: Sendable {
    case host
    case program
    case model(projection: ModelCapabilityProjection, function: String)
    case delegated_agent
}

public enum CapabilityInvocationError: Error, Sendable {
    case notInstalled(CapabilityReference)
    case notAvailable(CapabilityReference)
    case notAdvertised(CapabilityReference)
    case missingInferenceExecutor(InferenceIdentifier)
    case missingAgentModel(AgentIdentifier)
    case agentRequiresDelegation(AgentIdentifier)
}

/// Dispatches explicitly authorized semantic capabilities into their existing
/// execution boundaries. This is NOT a provider-schema projection and does not
/// grant authority merely because a registration exists in the Runtime.
public struct CapabilityDispatcher: Sendable {
    public let runtime: AgenticRuntime?
    public let capabilityState: AgentCapabilityState
    public let inventory: CapabilityInventory?
    public let services: RuntimeServices
    /// Host-issued invocation tree, independent of model-facing Tools.
    public let delegation: AgentDelegation?
    /// Trusted runner identity, never extracted from model-provided arguments.
    public let parentSessionID: String?
    public let configuration: AgentExecutor.Configuration
    public let observationHandler: ToolExecutionObservations.Observer?
    public let resolutionObserver: (@Sendable (ToolInvocation.Result) async -> Void)?

    /// Model and Program invocation need the inventory's actual executable
    /// bindings; no separate Runtime installation is required.
    public init(
        inventory: CapabilityInventory,
        services: RuntimeServices = .init(),
        delegation: AgentDelegation? = nil,
        parentSessionID: String? = nil,
        configuration: AgentExecutor.Configuration = .default,
        observationHandler: ToolExecutionObservations.Observer? = nil,
        resolutionObserver: (@Sendable (ToolInvocation.Result) async -> Void)? = nil
    ) {
        self.runtime = nil
        self.capabilityState = inventory.state
        self.inventory = inventory
        self.services = services
        self.delegation = delegation
        self.parentSessionID = parentSessionID
        self.configuration = configuration
        self.observationHandler = observationHandler
        self.resolutionObserver = resolutionObserver
    }

    public init(
        runtime: AgenticRuntime,
        capabilityState: AgentCapabilityState,
        inventory: CapabilityInventory? = nil,
        services: RuntimeServices = .init(),
        delegation: AgentDelegation? = nil,
        parentSessionID: String? = nil,
        configuration: AgentExecutor.Configuration = .default,
        observationHandler: ToolExecutionObservations.Observer? = nil,
        resolutionObserver: (@Sendable (ToolInvocation.Result) async -> Void)? = nil
    ) {
        self.runtime = runtime
        self.capabilityState = inventory?.state ?? capabilityState
        self.inventory = inventory
        self.services = services
        self.delegation = delegation
        self.parentSessionID = parentSessionID
        self.configuration = configuration
        self.observationHandler = observationHandler
        self.resolutionObserver = resolutionObserver
    }

    public func invoke(
        _ invocation: CapabilityInvocation,
        origin: CapabilityInvocationOrigin
    ) async throws -> CapabilityInvocation.Outcome {
        let target = invocation.reference
        let snapshot = await capabilityState.snapshot()
        let installed: AgentCapabilitySet
        if let inventory {
            installed = await inventory.snapshot().installed
        } else {
            installed = snapshot.installed
        }
        guard target.isVisible(in: installed) else {
            throw CapabilityInvocationError.notInstalled(target)
        }
        switch origin {
        case .host:
            // A trusted Host can use installed bindings without altering an
            // Agent's available or directly projected capability selection.
            break
        case .program:
            guard target.isVisible(in: snapshot.available) else {
                throw CapabilityInvocationError.notAvailable(target)
            }
        case .model(let projection, let function):
            guard projection.target(named: function) == target else {
                throw CapabilityInvocationError.notAdvertised(target)
            }
            guard target.isVisible(in: snapshot.available) else {
                throw CapabilityInvocationError.notAvailable(target)
            }
            // An exact request-bound function mapping remains valid when
            // future visibility changes. Disabling availability still revokes
            // live invocation authority above.
        case .delegated_agent:
            guard case .agent(let identifier, _, _) = invocation else {
                throw CapabilityInvocationError.notAvailable(target)
            }
            guard parentSessionID != nil,
                  delegation != nil else {
                throw CapabilityInvocationError.agentRequiresDelegation(identifier)
            }
            guard target.isVisible(in: snapshot.available) else {
                throw CapabilityInvocationError.notAvailable(target)
            }
        }

        switch invocation {
        case .tool(let call):
            // Preserve Tool preflight, ActionRisk, approval, and recovery;
            // never invoke the underlying registration directly.
            let tools: ToolRegistry
            if let inventory {
                tools = await inventory.tools()
            } else {
                guard let runtime else {
                    throw CapabilityInvocationError.notInstalled(target)
                }
                tools = runtime.tools
            }
            let effectiveCatalog: Catalog
            if let inventory {
                effectiveCatalog = await inventory.catalog()
            } else {
                effectiveCatalog = services.tooling.catalog
            }
            let inspections: [CapabilityInspection]
            if let inventory {
                inspections = await inventory.availableInspections()
            } else {
                guard let runtime else {
                    throw CapabilityInvocationError.notInstalled(target)
                }
                inspections = runtime.installed.capabilityInspections().filter {
                    $0.reference.isVisible(in: snapshot.available)
                }
            }
            let governed = GovernedFunctionCallResolver(
                registry: tools,
                visibleToolIdentifiers: [ToolIdentifier(call.name)],
                policy: configuration.toolExecutionPolicy,
                recovery: configuration.recovery,
                context: CapabilityContext(
                    workspace: services.tooling.workspace,
                    catalog: effectiveCatalog,
                    capabilities: capabilityState,
                    inspections: inspections,
                    services: services.tooling.services.archivingResults()
                ),
                approvalHandler: services.tooling.approvalHandler,
                observationHandler: observationHandler,
                resolutionObserver: resolutionObserver
            )
            let result = try await governed.resolve(call)
            return .tool(result)

        case .program(let identifier, let input, let realization):
            // A program a model calls knows the calling session (a Loa goal per session).
            var metadata = services.metadata
            if case .model = origin, let parentSessionID {
                metadata[ProgramContext.callerSessionMetadataKey] = parentSessionID
            }
            if let inventory {
                guard let program = await inventory.program(identifier) else {
                    throw ProgramExecutionError.bindingUnavailable(identifier)
                }
                return .program(try await program.execute(
                    input: input,
                    realization: realization,
                    services: services,
                    metadata: metadata
                ))
            }
            guard let runtime else {
                throw CapabilityInvocationError.notInstalled(target)
            }
            return .program(
                try await runtime.executeProgram(
                    identifiedBy: identifier,
                    input: input,
                    realization: realization,
                    services: services,
                    metadata: metadata
                )
            )

        case .inference(let identifier, let input, let realization):
            guard let executor = services.program.inference else {
                throw CapabilityInvocationError.missingInferenceExecutor(
                    identifier
                )
            }
            if let inventory {
                guard let inference = await inventory.inference(identifier) else {
                    throw InferenceRegistryError.unknownInference(identifier)
                }
                return .inference(try await inference.execute(
                    input: input,
                    realization: realization,
                    using: executor
                ))
            }
            guard let runtime else {
                throw CapabilityInvocationError.notInstalled(target)
            }
            return .inference(
                try await runtime.executeInference(
                    identifiedBy: identifier,
                    input: input,
                    realization: realization,
                    using: executor
                )
            )

        case .agent(let identifier, let request, let sessionID):
            guard let model = services.model else {
                throw CapabilityInvocationError.missingAgentModel(identifier)
            }
            if case .host = origin {
                guard let runtime else {
                    throw CapabilityInvocationError.notInstalled(target)
                }
                return .agent(try await runtime.runAgent(
                    identifiedBy: identifier,
                    request: request,
                    model: model,
                    configuration: configuration,
                    tooling: services.tooling,
                    recording: services.recording,
                    sessionID: sessionID
                ))
            }
            guard let parentSessionID,
                  let delegation else {
                throw CapabilityInvocationError.agentRequiresDelegation(identifier)
            }
            return .agent(try await delegation.run(
                identifier,
                request: request,
                from: parentSessionID,
                sessionID: sessionID,
                model: model,
                configuration: configuration,
                tooling: services.tooling,
                recording: services.recording
            ))
        }
    }
}

public extension CapabilityReference {
    func isVisible(
        in capabilities: AgentCapabilitySet
    ) -> Bool {
        switch self {
        case .tool(let identifier):
            return capabilities.tools.contains(identifier)
        case .program(let identifier):
            return capabilities.programs.contains(identifier)
        case .inference(let identifier):
            return capabilities.inferences.contains(identifier)
        case .agent(let identifier):
            return capabilities.agents.contains(identifier)
        }
    }
}
