import Agentic
import Primitives

public struct AgenticApplicationIdentifier:
    StringIdentifier
{
    public let rawValue: String

    public init(
        rawValue: String
    ) {
        self.rawValue = rawValue
    }
}

public struct AgenticApplication:
    Sendable,
    Identifiable
{
    public let identifier: AgenticApplicationIdentifier
    public let title: String
    public let metadata: [String: String]

    public let catalog: Catalog
    public let toolBindings: [ToolBinding]
    public let programBindings: [ProgramBinding]
    public let inferenceBindings: [InferenceBinding]
    public let adapterRegistrations: [any InferenceAdapter]
    public let instructionDerivers: [any InstructionDeriving]
    public let agentBindings: [AgentBinding]

    /// Compatibility view for consumers that inspect authored definitions.
    /// Does not own a second set of installed Agents.
    public var agentDefinitions: [AgentDefinition] {
        agentBindings.map(\.definition)
    }
    public let launchEntries: [ApplicationLaunchEntry]
    public let gatewayFactories: [AgentModelGatewayFactory]
    public let modelProviders: [any AgentModelProvider]
    public let modelSelection: ApplicationModelSelection

    public init(
        identifier: AgenticApplicationIdentifier,
        title: String? = nil,
        metadata: [String: String] = [:],
        components: [AgenticApplicationComponent] = []
    ) {
        var catalog = Catalog.none
        var toolBindings: [ToolBinding] = []
        var programBindings: [ProgramBinding] = []
        var inferenceBindings: [InferenceBinding] = []
        var adapterRegistrations: [any InferenceAdapter] = []
        var instructionDerivers: [any InstructionDeriving] = []
        var agentBindings: [AgentBinding] = []
        var launchEntries: [ApplicationLaunchEntry] = []
        var gatewayFactories: [AgentModelGatewayFactory] = []
        var modelProviders: [any AgentModelProvider] = []
        var modelSelection = ApplicationModelSelection()

        for component in components {
            switch component {
            case .catalog(let contribution):
                catalog = catalog + contribution

            case .tools(let bindings):
                toolBindings.append(contentsOf: bindings)

            case .programs(let registrations):
                programBindings.append(
                    contentsOf: registrations
                )

            case .inferences(let registrations):
                inferenceBindings.append(
                    contentsOf: registrations
                )

            case .adapters(let registrations):
                adapterRegistrations.append(contentsOf: registrations)

            case .instructionDerivers(let derivers):
                instructionDerivers.append(contentsOf: derivers)

            case .agents(let bindings):
                agentBindings.append(contentsOf: bindings)

            case .launches(let entries):
                launchEntries.append(
                    contentsOf: entries
                )

            case .gateways(let registrations):
                gatewayFactories.append(
                    contentsOf: registrations
                )

            case .modelProviders(let providers):
                modelProviders.append(
                    contentsOf: providers
                )

            case .modelSelection(let configuration):
                modelSelection = configuration
            }
        }

        self.identifier = identifier
        self.title = title ?? identifier.rawValue
        self.metadata = metadata
        self.catalog = catalog
        self.toolBindings = toolBindings
        self.programBindings = programBindings
        self.inferenceBindings = inferenceBindings
        self.adapterRegistrations = adapterRegistrations
        self.instructionDerivers = instructionDerivers
        self.agentBindings = agentBindings
        self.launchEntries = launchEntries
        self.gatewayFactories = gatewayFactories
        self.modelProviders = modelProviders
        self.modelSelection = modelSelection
    }

    public init(
        identifier: AgenticApplicationIdentifier,
        title: String? = nil,
        metadata: [String: String] = [:],
        @AgenticApplicationBuilder
        _ content: () throws -> [AgenticApplicationComponent]
    ) rethrows {
        self.init(
            identifier: identifier,
            title: title,
            metadata: metadata,
            components: try content()
        )
    }

    public var id: AgenticApplicationIdentifier {
        identifier
    }
}

public extension Agentic {
    static func application(
        _ identifier: AgenticApplicationIdentifier,
        title: String? = nil,
        metadata: [String: String] = [:],
        @AgenticApplicationBuilder
        _ content: () throws -> [AgenticApplicationComponent]
    ) rethrows -> AgenticApplication {
        try AgenticApplication(
            identifier: identifier,
            title: title,
            metadata: metadata,
            components: content()
        )
    }
}
