import Agentic

/// Runtime authority derived from one installed Agent definition.
///
/// Authored availability and visibility are resolved independently, then bounded
/// by the executable Runtime universe so that:
///
/// visible ⊆ available ⊆ installed
public struct AgentRealization:
    Sendable
{
    public let definition: AgentDefinition
    public let requestedAvailable: AgentCapabilitySet
    public let requestedVisible: AgentCapabilitySet
    public let installed: AgentCapabilitySet
    public let available: AgentCapabilitySet
    public let visible: AgentCapabilitySet

    init(
        definition: AgentDefinition,
        requestedAvailable: AgentCapabilitySet,
        requestedVisible: AgentCapabilitySet,
        installed: AgentCapabilitySet,
        available: AgentCapabilitySet,
        visible: AgentCapabilitySet
    ) {
        self.definition = definition
        self.requestedAvailable = requestedAvailable
        self.requestedVisible = requestedVisible
        self.installed = installed
        self.available = available
        self.visible = visible
    }

    public var identifier: AgentIdentifier {
        definition.identifier
    }

    public var instructions: String? {
        definition.instructions
    }

    /// Exact content and authored references retained by AgentDefinition.
    public var instructionSnapshot: InstructionSnapshot? {
        definition.instructionSnapshot
    }

    public var modelSelection: AgentModelSelection {
        definition.modelSelection
    }

    public var delegation: AgentDelegationPolicy {
        definition.delegation
    }

    /// What the runtime adds before the first request.
    public var grants: AgentCapabilityGrants {
        definition.capabilities.grants
    }

    /// How the capabilities reach the provider.
    public var exposure: AgentCapabilityExposure {
        definition.capabilities.exposure
    }

    public func makeCapabilityState() -> AgentCapabilityState {
        AgentCapabilityState(
            installed: installed,
            available: available,
            visible: visible
        )
    }

}

extension AgentRealization {
    static func materialize(
        definition: AgentDefinition,
        installed: InstalledCapabilities
    ) -> Self {
        let requestedAvailable = installed.catalog.resolve(
            definition.capabilities.available
        )
        let requestedVisible = installed.catalog.resolve(
            definition.capabilities.visible
        )
        // Agents are only invoked through delegation, so an Agent the policy
        // does not allow is not available: discovery never offers it.
        let delegable = definition.delegation.enabled
            ? installed.catalog.resolve(
                AgentCapabilityScope(agents: definition.delegation.allowedAgents)
            ).agents
            : []
        // Grants (the owner's context, discovery, readers) are added by the
        // loop before the first request, not here.
        let bounded = requestedAvailable.intersecting(installed.capabilities)
        // An exposure's entry points are available and visible: they reach only what
        // the agent may (a program's tool calls are scoped to `available`).
        let entries = definition.capabilities.exposure.entrySet.intersecting(installed.capabilities)
        let available = AgentCapabilitySet(
            tools: bounded.tools,
            programs: bounded.programs,
            inferences: bounded.inferences,
            agents: bounded.agents.filter(delegable.contains)
        ).union(entries)
        let visible = requestedVisible.intersecting(available).union(entries)
        return .init(
            definition: definition,
            requestedAvailable: requestedAvailable,
            requestedVisible: requestedVisible,
            installed: installed.capabilities,
            available: available,
            visible: visible
        )
    }
}

// IF deciding to check Agent install that has no application level install
// matters less for in-swift, more for LOA syntax?
// -----
// let missing = requestedVisible.subtracting(installed.capabilities)
// guard missing == .none else {
//     throw AgentRealizationError.missingInstalledCapabilities(missing)
// }

// let notAvailable = requestedVisible.subtracting(requestedAvailable)
// guard notAvailable == .none else {
//     throw AgentRealizationError.visibleNotAvailable(notAvailable)
// }
