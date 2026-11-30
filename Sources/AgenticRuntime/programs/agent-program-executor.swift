import Agentic
import Foundation
import Primitives

public struct ProgramExecutor: Sendable {
    public var services: RuntimeServices

    public init(
        services: RuntimeServices = .init()
    ) {
        self.services = services
    }

    public func execute<ProgramType: Program>(
        _ program: ProgramType,
        input: ProgramType.Input,
        realization: ProgramRealization<ProgramType>? = nil,
        sessionID: String? = nil,
        metadata: [String: String] = [:]
    ) async throws -> ProgramExecution<ProgramType> {
        try await run(
            program,
            input: input,
            realization: realization,
            sessionID: sessionID
                ?? "program-\(UUID().uuidString)",
            metadata: metadata,
            resume: nil
        )
    }

    public func resume<ProgramType: Program>(
        _ program: ProgramType,
        from checkpoint: ProgramCheckpoint,
        interaction response: Run.Interaction.Response
    ) async throws -> ProgramExecution<ProgramType> {
        let resume = try ProgramCheckpoint.Resume<ProgramType>(
            checkpoint: checkpoint,
            response: response
        )

        return try await run(
            program,
            input: resume.input,
            realization: resume.realization,
            sessionID: resume.sessionID,
            metadata: resume.metadata,
            resume: resume
        )
    }

    private func run<ProgramType: Program>(
        _ program: ProgramType,
        input: ProgramType.Input,
        realization: ProgramRealization<ProgramType>?,
        sessionID: String,
        metadata: [String: String],
        resume: ProgramCheckpoint.Resume<ProgramType>?
    ) async throws -> ProgramExecution<ProgramType> {
        let inputValue = try JSONCoding.default.value(input)
        let realizationValue: JSONValue?

        if let realization {
            realizationValue = try JSONCoding.default.value(realization)
        } else {
            realizationValue = nil
        }

        let trace = ProgramExecutionTrace(
            replaySteps: resume?.completedSteps ?? [],
            expectedSuspendedStep: resume?.suspendedStep,
            interruption: services.program.interruption
        )
        let startedAt = resume?.startedAt ?? Date()
        let executionMetadata = services.metadata.merging(
            metadata
        ) { _, new in
            new
        }
        let resumeControl = resume.map {
            ProgramResumeControl(resume: $0)
        }
        let userInput = ProgramRecordingUserInputExecutor(
            trace: trace,
            resumeControl: resumeControl
        )

        let inference: (any ProgramInferenceExecuting)?
        if let inferenceExecutor = services.program.inference {
            inference = ProgramRecordingInferenceExecutor<ProgramType>(
                executor: inferenceExecutor,
                realization: realization,
                trace: trace
            )
        } else {
            inference = nil
        }

        let tools: (any ProgramToolExecuting)?
        if let toolExecutor = services.program.tools {
            tools = ProgramRecordingToolExecutor(
                executor: toolExecutor,
                trace: trace,
                resumeControl: resumeControl
            )
        } else {
            tools = nil
        }

        let programs: (any ProgramExecuting)?
        if let nested = services.program.programs {
            programs = ProgramRecordingProgramExecutor(
                programs: nested,
                trace: trace
            )
        } else {
            programs = nil
        }

        let context = ProgramContext(
            capability: services.program.capability ?? .init(),
            inference: inference,
            tools: tools,
            programs: programs,
            userInput: userInput,
            artifacts: services.artifacts,
            metadata: executionMetadata
        )

        func interruptedExecution(
            _ request: Run.Interruption
        ) async -> ProgramExecution<ProgramType> {
            let completedAt = Date()
            let steps = await trace.snapshot()
            return .init(
                output: nil,
                record: .init(
                    sessionID: sessionID,
                    programIdentifier: ProgramType.definition.identifier,
                    input: inputValue,
                    steps: steps,
                    outcome: .interrupted,
                    interruption: request,
                    startedAt: startedAt,
                    completedAt: completedAt,
                    durationMilliseconds: agentProgramElapsedMilliseconds(
                        from: startedAt,
                        to: completedAt
                    ),
                    metadata: executionMetadata
                )
            )
        }

        do {
            let output = try await program.run(
                input,
                in: context
            )

            if let request = await services.program.interruption?.current() {
                return await interruptedExecution(request)
            }

            if let resumeControl {
                try await resumeControl.requireConsumed()
            }

            let outputValue = try JSONCoding.default.value(output)
            let completedAt = Date()
            let steps = await trace.snapshot()
            let record = ProgramExecutionRecord(
                sessionID: sessionID,
                programIdentifier: ProgramType.definition.identifier,
                input: inputValue,
                output: outputValue,
                steps: steps,
                outcome: .succeeded,
                startedAt: startedAt,
                completedAt: completedAt,
                durationMilliseconds: agentProgramElapsedMilliseconds(
                    from: startedAt,
                    to: completedAt
                ),
                metadata: executionMetadata
            )

            return .init(
                output: output,
                record: record
            )
        } catch let asked as AccessAsked {
            // The run asks the operator for the grant; the model calls the program again.
            throw asked
        } catch let signal as ProgramInterruptionSignal {
            return await interruptedExecution(signal.request)
        } catch let signal as ProgramSuspensionSignal {
            if let request = await services.program.interruption?.current() {
                return await interruptedExecution(request)
            }
            let completedAt = Date()
            let steps = await trace.snapshot()

            guard let suspendedStep = steps.first(
                where: { step in
                    step.suspension?.id == signal.suspension.id
                }
            ) else {
                throw ProgramReplayError.step_mismatch(
                    index: steps.count
                )
            }

            let checkpoint = ProgramCheckpoint(
                sessionID: sessionID,
                programIdentifier: ProgramType.definition.identifier,
                input: inputValue,
                realization: realizationValue,
                completedSteps: steps.filter { step in
                    step.index < suspendedStep.index
                },
                suspendedStep: suspendedStep,
                suspension: signal.suspension,
                startedAt: startedAt,
                metadata: executionMetadata
            )
            let record = ProgramExecutionRecord(
                sessionID: sessionID,
                programIdentifier: ProgramType.definition.identifier,
                input: inputValue,
                steps: steps,
                outcome: .suspended,
                suspension: signal.suspension,
                checkpoint: checkpoint,
                startedAt: startedAt,
                completedAt: completedAt,
                durationMilliseconds: agentProgramElapsedMilliseconds(
                    from: startedAt,
                    to: completedAt
                ),
                metadata: executionMetadata
            )

            return .init(
                output: nil,
                record: record
            )
        } catch {
            if let request = await services.program.interruption?.current() {
                return await interruptedExecution(request)
            }
            let completedAt = Date()
            let steps = await trace.snapshot()
            let record = ProgramExecutionRecord(
                sessionID: sessionID,
                programIdentifier: ProgramType.definition.identifier,
                input: inputValue,
                steps: steps,
                outcome: .failed,
                failure: .init(error: error),
                startedAt: startedAt,
                completedAt: completedAt,
                durationMilliseconds: agentProgramElapsedMilliseconds(
                    from: startedAt,
                    to: completedAt
                ),
                metadata: executionMetadata
            )

            return .init(
                output: nil,
                record: record
            )
        }
    }
}
