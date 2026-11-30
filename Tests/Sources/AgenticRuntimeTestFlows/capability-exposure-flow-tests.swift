import Agentic
import AgenticRuntime
import TestFlows

private struct ExposureEntryProgram: Program {
    typealias Input = String
    typealias Output = String

    static let definition = ProgramDefinition(
        identifier: ProgramIdentifier(rawValue: "fixture.exposure.entry"),
        purpose: "The entry point the model calls."
    )

    func run(_ input: Input, in _: ProgramContext) async throws -> Output { input }
}

private struct ExposureOtherProgram: Program {
    typealias Input = String
    typealias Output = String

    static let definition = ProgramDefinition(
        identifier: ProgramIdentifier(rawValue: "fixture.exposure.other"),
        purpose: "Available to the agent, reached only through the entry point in .through."
    )

    func run(_ input: Input, in _: ProgramContext) async throws -> Output { input }
}

private enum ExposureThroughAgent: Agent {
    typealias Input = String
    typealias Output = String

    static let purpose = "Reaches its capabilities only through the entry point."

    static let definition = AgentDefinition(
        identifier: AgentIdentifier(rawValue: "fixture.exposure.through"),
        purpose: purpose,
        capabilities: AgentCapabilities(
            available: .init(programs: .init(members: [ExposureOtherProgram.definition.identifier])),
            visible: .init(programs: .init(members: [ExposureOtherProgram.definition.identifier])),
            exposure: .through([.program(ExposureEntryProgram.definition.identifier)])
        )
    )
}

extension AgenticProgramRuntimeFlowTesting {
    static func runCapabilityExposure() async throws -> [TestDiagnostic] {
        let application = Agentic.application("fixture.exposure") {
            install(ExposureEntryProgram())
            install(ExposureOtherProgram())
            install(ExposureThroughAgent.self)
        }
        let runtime = try await AgenticRuntime(application: application)
        let realization = try runtime.realizeAgent(identifiedBy: ExposureThroughAgent.definition.identifier)
        let entry = CapabilityReference.program(ExposureEntryProgram.definition.identifier)
        let other = CapabilityReference.program(ExposureOtherProgram.definition.identifier)

        try Expect.equal(realization.exposure.route, .through, "the agent's exposure is realized")
        try Expect.equal(
            realization.available.programs.contains(ExposureEntryProgram.definition.identifier),
            true,
            "the entry point is available without being declared available"
        )

        let inventory = CapabilityInventory(installed: runtime.installed, state: realization.makeCapabilityState())
        let through = try await inventory.modelProjection(declared: [entry], callableBeyondDeclared: false)
        try Expect.equal(through.name(for: entry) != nil, true, "the entry point is declared")
        try Expect.equal(through.name(for: other) == nil, true, "nothing else is callable natively")

        let native = try await inventory.modelProjection(declared: [entry])
        try Expect.equal(native.name(for: other) != nil, true, "natively the rest of available is callable by name")

        return [.field("exposure", realization.exposure.route.rawValue)]
    }
}
