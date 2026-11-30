import Agentic
import Primitives

/// An Agent-scoped, copy-on-write view of the application's installed bindings.
/// Installing, enabling, and exposing are separate operations.
public actor CapabilityInventory {
    public typealias Subset = AgentCapabilitySet
    public let state: AgentCapabilityState
    private var entries: InstalledCapabilities
    private var revisionNumber: UInt64 = 0

    public init(installed: InstalledCapabilities, state: AgentCapabilityState) {
        self.entries = installed
        self.state = state
    }

    public init(
        tools: ToolRegistry = .init(),
        catalog: Catalog = .none,
        programs: [ProgramBinding] = [],
        inferences: [InferenceBinding] = [],
        agents: [AgentBinding] = [],
        state: AgentCapabilityState
    ) {
        self.entries = InstalledCapabilities(
            tools: tools, catalog: catalog, programs: programs,
            inferences: inferences, agents: agents
        )
        self.state = state
    }

    public var revision: UInt64 { revisionNumber }
    public func tools() -> ToolRegistry { entries.tools }

    /// The installed bindings this inventory reads.
    func installedCapabilities() -> InstalledCapabilities { entries }
    public func catalog() -> Catalog { entries.catalog }
    /// Inspections of the capabilities this agent may invoke now: installed and available.
    /// What a capability's context carries.
    public func availableInspections() async -> [CapabilityInspection] {
        let available = await state.snapshot().available
        return entries.capabilityInspections().filter { $0.reference.isVisible(in: available) }
    }

    /// Canonical model function projection over this Agent's executable view:
    /// `declared` sent to the provider in this order (the visible set when
    /// nil), and every other available capability callable by name. A
    /// declared capability no longer available stays declared, so the
    /// definitions hold; invocation refuses it. The snapshot is captured
    /// with the inventory read; no second registry of model functions is
    /// maintained.
    public func modelProjection(
        declared: [CapabilityReference]? = nil,
        callableBeyondDeclared: Bool = true
    ) async throws -> ModelCapabilityProjection {
        let snapshot = await state.snapshot()
        return try entries.modelProjection(
            declared: try declared?.filter { $0.isVisible(in: snapshot.installed) }
                ?? entries.modelProjection(visible: snapshot.visible).entries.map(\.target),
            callable: callableBeyondDeclared ? snapshot.available : .init()
        )
    }

    /// A capability's contract as a definition would carry it, in core
    /// form: required fields in full, optional ones abbreviated.
    public func contract(
        for reference: CapabilityReference
    ) throws -> ToolDescriptor {
        let entry = try entries.projectionEntry(for: reference, named: reference.providerName)
        return ToolDescriptor(
            name: entry.function.name,
            description: entry.function.description,
            input: entry.function.input
        ).core
    }

    /// The visible set in the order it is declared in: by provider name.
    public func visibleDeclarations() async throws -> [CapabilityReference] {
        try entries.modelProjection(visible: await state.snapshot().visible).entries.map(\.target)
    }

    /// Native Tool transport remains Tool-specific, but definitions are
    /// derived from the same installed bindings and visible selection.
    public func modelFacingToolDefinitions() async throws -> [ToolDescriptor] {
        let visible = await state.snapshot().visible
        return try entries.tools.modelFacingDefinitions(for: visible.tools)
    }
    public func adapters() -> InferenceAdapterCatalog { entries.adapters }
    public func program(_ id: ProgramIdentifier) -> ProgramBinding? {
        entries.program(id)
    }
    public func inference(_ id: InferenceIdentifier) -> InferenceBinding? {
        entries.inference(id)
    }
    public func agent(_ id: AgentIdentifier) -> AgentDefinition? {
        entries.agentBinding(id)?.definition
    }
    public func agentBinding(_ id: AgentIdentifier) -> AgentBinding? {
        entries.agentBinding(id)
    }

    /// Adapter installation never grants or exposes an Agent-callable capability.
    public func install(_ adapter: any InferenceAdapter) throws {
        var updated = entries
        try updated.install(adapter)
        entries = updated
        revisionNumber &+= 1
    }

    public func install<A: InferenceAdapterFor>(_ adapter: A) throws {
        try install(TypedInferenceAdapter(adapter))
    }

    @discardableResult
    public func install<T: Tool>(
        _ tool: T,
        modelContract: ToolModelContract? = nil
    ) async throws -> AgentCapabilityState.Snapshot {
        var updated = entries
        try updated.install(tool, modelContract: modelContract)
        entries = updated
        revisionNumber &+= 1
        return await state.install(.init(tools: [T.definition.identifier]))
    }

    @discardableResult
    public func install(
        _ binding: ProgramBinding
    ) async throws -> AgentCapabilityState.Snapshot {
        var updated = entries
        try updated.install(binding)
        entries = updated
        revisionNumber &+= 1
        return await state.install(.init(programs: [binding.identifier]))
    }

    @discardableResult
    public func install(
        _ binding: InferenceBinding
    ) async throws -> AgentCapabilityState.Snapshot {
        var updated = entries
        try updated.install(binding)
        entries = updated
        revisionNumber &+= 1
        return await state.install(.init(inferences: [binding.identifier]))
    }

    @discardableResult
    public func install(
        _ binding: AgentBinding
    ) async throws -> AgentCapabilityState.Snapshot {
        var updated = entries
        try updated.install(binding)
        entries = updated
        revisionNumber &+= 1
        return await state.install(.init(agents: [binding.definition.identifier]))
    }

    /// Apply the entire capability batch or none of it.
    @discardableResult
    public func install(
        _ installation: Installation
    ) async throws -> AgentCapabilityState.Snapshot {
        var updated = entries
        try updated.install(installation)
        let newlyInstalled = updated.capabilities.subtracting(entries.capabilities)
        entries = updated
        revisionNumber &+= 1
        return await state.install(newlyInstalled)
    }

    @discardableResult
    public func install<P: Program>(
        _ program: P,
        realization: ProgramRealization<P>? = nil
    ) async throws -> AgentCapabilityState.Snapshot {
        try await install(ProgramBinding(program, defaultRealization: realization))
    }

    @discardableResult
    public func install<I: Inference>(
        _ inference: I.Type,
        realization: InferenceRealizationConfiguration? = nil
    ) async throws -> AgentCapabilityState.Snapshot {
        try await install(InferenceBinding(inference, defaultRealization: realization))
    }

    @discardableResult
    public func install<A: Agent>(
        _ agent: A.Type
    ) async throws -> AgentCapabilityState.Snapshot {
        try await install(AgentBinding(agent))
    }

    @discardableResult
    public func enable(
        _ selection: AgentCapabilitySet
    ) async throws -> AgentCapabilityState.Snapshot {
        let missing = selection.subtracting(entries.capabilities)
        guard missing == .none else {
            throw AgentCapabilityMutationError.notInstalled(missing)
        }
        let snapshot = try await state.enable(selection)
        revisionNumber &+= 1
        return snapshot
    }

    @discardableResult
    public func expose(
        _ selection: AgentCapabilitySet
    ) async throws -> AgentCapabilityState.Snapshot {
        let snapshot = try await state.expose(selection)
        revisionNumber &+= 1
        return snapshot
    }

    @discardableResult
    public func disable(
        _ selection: AgentCapabilitySet
    ) async -> AgentCapabilityState.Snapshot {
        let snapshot = await state.disable(selection)
        revisionNumber &+= 1
        return snapshot
    }

    @discardableResult
    public func hide(
        _ selection: AgentCapabilitySet
    ) async -> AgentCapabilityState.Snapshot {
        let snapshot = await state.unexpose(selection)
        revisionNumber &+= 1
        return snapshot
    }

    public func snapshot() async -> AgentCapabilityState.Snapshot {
        await state.snapshot()
    }
}

public enum CapabilityInventoryError: Error, Sendable {
    case duplicateProgram(ProgramIdentifier)
    case duplicateInference(InferenceIdentifier)
    case duplicateAgent(AgentIdentifier)
    case duplicateInstructionDeriver(InstructionIdentifier)
    case notCapabilityInstallation
}

private func capabilitiesOf<D: Domain>(_ domain: D.Type) -> Installation {
    install(domain)
}

public extension CapabilityInventory {
    @discardableResult
    func install<D: Domain>(
        _ domain: D.Type
    ) async throws -> AgentCapabilityState.Snapshot {
        try await install(capabilitiesOf(domain))
    }
}

