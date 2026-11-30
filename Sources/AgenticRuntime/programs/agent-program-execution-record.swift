import Agentic
import Foundation
import Primitives

public enum ProgramExecutionOutcome:
    String,
    Sendable,
    Codable,
    Hashable
{
    case succeeded
    case suspended
    case failed
    case interrupted
}

public enum ProgramStepKind:
    Sendable,
    Codable,
    Hashable
{
    case inference(
        site: InferenceSiteIdentifier,
        inference: InferenceIdentifier
    )
    case tool(ToolIdentifier)
    case user_input
    case program(ProgramIdentifier)
}

/// A step kind is one key: `{"tool":"io_tool_find"}`, `{"program":"…"}`,
/// `{"inference":{"site":…,"inference":…}}`, `{"user_input":true}`.
extension ProgramStepKind {
    private enum Kind: String, CodingKey {
        case inference, tool, user_input, program
    }

    private enum InferenceKey: String, CodingKey {
        case site, inference
    }

    /// Records written before the named form: `{"tool":{"_0":"io_tool_find"}}`.
    private enum Positional: String, CodingKey {
        case _0
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Kind.self)
        guard let kind = container.allKeys.first, container.allKeys.count == 1 else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "A program step kind is one key: inference, tool, user_input or program.")
            )
        }
        func identifier() throws -> String {
            if let named = try? container.decode(String.self, forKey: kind) { return named }
            return try container.nestedContainer(keyedBy: Positional.self, forKey: kind).decode(String.self, forKey: ._0)
        }
        switch kind {
        case .inference:
            let fields = try container.nestedContainer(keyedBy: InferenceKey.self, forKey: .inference)
            self = .inference(
                site: try fields.decode(InferenceSiteIdentifier.self, forKey: .site),
                inference: try fields.decode(InferenceIdentifier.self, forKey: .inference)
            )
        case .tool:
            self = .tool(ToolIdentifier(rawValue: try identifier()))
        case .user_input:
            self = .user_input
        case .program:
            self = .program(ProgramIdentifier(rawValue: try identifier()))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Kind.self)
        switch self {
        case .inference(let site, let inference):
            var fields = container.nestedContainer(keyedBy: InferenceKey.self, forKey: .inference)
            try fields.encode(site, forKey: .site)
            try fields.encode(inference, forKey: .inference)
        case .tool(let identifier):
            try container.encode(identifier.rawValue, forKey: .tool)
        case .user_input:
            try container.encode(true, forKey: .user_input)
        case .program(let identifier):
            try container.encode(identifier.rawValue, forKey: .program)
        }
    }
}

public struct ProgramFailureRecord:
    Sendable,
    Codable,
    Hashable
{
    public var type: String
    public var message: String

    public init(
        type: String,
        message: String
    ) {
        self.type = type
        self.message = message
    }

    public init(
        error: any Error
    ) {
        self.type = String(
            reflecting: Swift.type(of: error)
        )

        if let localized = error as? any LocalizedError,
           let description = localized.errorDescription
        {
            self.message = description
        } else {
            self.message = String(
                describing: error
            )
        }
    }
}

public struct ProgramStepRecord:
    Sendable,
    Codable,
    Hashable
{
    public struct Inference:
        Sendable,
        Codable,
        Hashable
    {
        public var realization: InferenceRealizationConfiguration?
        public var execution: InferenceExecutionRecord?

        public init(
            realization: InferenceRealizationConfiguration? = nil,
            execution: InferenceExecutionRecord? = nil
        ) {
            self.realization = realization
            self.execution = execution
        }
    }

    public var index: Int
    public var kind: ProgramStepKind
    public var input: JSONValue
    public var output: JSONValue?
    public var toolResult: FunctionCall.Response?
    public var inference: Inference
    public var recovery: Recovery.Record?
    public var suspension: Run.Suspension?
    public var failure: ProgramFailureRecord?
    public var startedAt: Date
    public var completedAt: Date
    public var durationMilliseconds: Int
    public var metadata: [String: String]

    public init(
        index: Int,
        kind: ProgramStepKind,
        input: JSONValue,
        output: JSONValue? = nil,
        toolResult: FunctionCall.Response? = nil,
        inference: Inference = .init(),
        recovery: Recovery.Record? = nil,
        suspension: Run.Suspension? = nil,
        failure: ProgramFailureRecord? = nil,
        startedAt: Date,
        completedAt: Date,
        durationMilliseconds: Int,
        metadata: [String: String] = [:]
    ) {
        self.index = index
        self.kind = kind
        self.input = input
        self.output = output
        self.toolResult = toolResult
        self.inference = inference
        self.recovery = recovery
        self.suspension = suspension
        self.failure = failure
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.durationMilliseconds = durationMilliseconds
        self.metadata = metadata
    }
}

public struct ProgramExecutionRecord:
    Sendable,
    Codable,
    Hashable
{
    public var sessionID: String?
    public var programIdentifier: ProgramIdentifier
    public var input: JSONValue
    public var output: JSONValue?
    public var steps: [ProgramStepRecord]
    public var outcome: ProgramExecutionOutcome
    public var suspension: Run.Suspension?
    public var checkpoint: ProgramCheckpoint?
    public var failure: ProgramFailureRecord?
    public var interruption: Run.Interruption?
    public var startedAt: Date
    public var completedAt: Date
    public var durationMilliseconds: Int
    public var metadata: [String: String]

    public init(
        sessionID: String? = nil,
        programIdentifier: ProgramIdentifier,
        input: JSONValue,
        output: JSONValue? = nil,
        steps: [ProgramStepRecord] = [],
        outcome: ProgramExecutionOutcome,
        suspension: Run.Suspension? = nil,
        checkpoint: ProgramCheckpoint? = nil,
        failure: ProgramFailureRecord? = nil,
        interruption: Run.Interruption? = nil,
        startedAt: Date,
        completedAt: Date,
        durationMilliseconds: Int,
        metadata: [String: String] = [:]
    ) {
        self.sessionID = sessionID
        self.programIdentifier = programIdentifier
        self.input = input
        self.output = output
        self.steps = steps
        self.outcome = outcome
        self.suspension = suspension
        self.checkpoint = checkpoint
        self.failure = failure
        self.interruption = interruption
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.durationMilliseconds = durationMilliseconds
        self.metadata = metadata
    }

    public var isSuspended: Bool {
        outcome == .suspended
    }

    public var isInterrupted: Bool {
        outcome == .interrupted
    }

    public var interactionRequest: Run.Interaction.Request? {
        checkpoint?.interactionRequest
    }
}

public struct ProgramExecution<ProgramType: Program>:
    Sendable
{
    public var output: ProgramType.Output?
    public var record: ProgramExecutionRecord

    public init(
        output: ProgramType.Output?,
        record: ProgramExecutionRecord
    ) {
        self.output = output
        self.record = record
    }

    public var isSucceeded: Bool {
        record.outcome == .succeeded
    }

    public var isSuspended: Bool {
        record.outcome == .suspended
    }

    public var isFailed: Bool {
        record.outcome == .failed
    }

    public var isInterrupted: Bool {
        record.outcome == .interrupted
    }

    public var interactionRequest: Run.Interaction.Request? {
        record.interactionRequest
    }
}

extension ProgramStepRecord {
    var replayableToolFailure: ProgramToolFailure? {
        guard case .tool(let identifier) = kind,
              let toolResult,
              ToolIdentifier(toolResult.call.name) == identifier,
              toolResult.isError,
              failure?.type
                == String(reflecting: ProgramToolFailure.self)
        else {
            return nil
        }

        return ProgramToolFailure(
            tool: identifier,
            result: toolResult,
            recovery: recovery
        )
    }

    /// A call stored as an intent for a program that can go on without it: replayed as
    /// the same deferral, so a resumed program never proposes the call twice.
    var replayableToolDeferral: ProgramToolDeferral? {
        guard case .tool(let identifier) = kind,
              failure?.type == String(reflecting: ProgramToolDeferral.self),
              let intent = metadata[Self.deferredIntentKey]
        else {
            return nil
        }

        return ProgramToolDeferral(
            tool: identifier,
            intent: intent
        )
    }

    static let deferredIntentKey = "deferred_intent"

    /// A call refused because the tool is not available to the agent: replayed as the same
    /// refusal, so a resumed program sees what it saw.
    var replayableAvailabilityRefusal: ProgramContextError? {
        guard case .tool(let identifier) = kind,
              metadata[Self.unavailableToolKey] == identifier.rawValue
        else {
            return nil
        }
        return .toolNotAvailable(identifier)
    }

    static let unavailableToolKey = "unavailable_tool"

    var isReplayableCompletedStep: Bool {
        guard suspension == nil else {
            return false
        }

        if output != nil,
           failure == nil
        {
            return true
        }

        return replayableToolFailure != nil
            || replayableToolDeferral != nil
            || replayableAvailabilityRefusal != nil
    }
}

func agentProgramElapsedMilliseconds(
    from startedAt: Date,
    to completedAt: Date
) -> Int {
    max(
        0,
        Int(
            (completedAt.timeIntervalSince(startedAt) * 1_000)
                .rounded()
        )
    )
}

public extension ProgramExecutionRecord {
    /// What a model that called the program reads: the program's output on success, one
    /// line otherwise. The record itself (input, steps with each tool's raw output, timings)
    /// stays in the session log.
    var modelText: String {
        switch outcome {
        case .succeeded:
            guard let output else { return "completed" }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return (try? encoder.encode(output)).map { String(decoding: $0, as: UTF8.self) } ?? "completed"
        case .failed:
            return "failed: \(failure?.message ?? "the program failed")"
        case .suspended:
            // What it waits on, so the model need not search the log for it.
            if let pending = suspension?.pendingApproval {
                return "suspended: \(pending.functionCall.name) needs the owner's approval (\(pending.preflight.summary)); nothing after it ran"
            }
            return "suspended: waiting for the owner\(suspension.map { " (\($0.reason.interactionKind.rawValue))" } ?? "")"
        case .interrupted:
            return "interrupted\(failure.map { ": \($0.message)" } ?? "")"
        }
    }
}
