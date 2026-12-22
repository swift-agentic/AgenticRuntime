import Agentic

public struct AgentStreamAccumulator: Sendable {
    public private(set) var partial: AgentPartialResponse
    public private(set) var completedResponse: AgentResponse?

    public init(
        messageID: String
    ) {
        self.partial = .init(
            messageID: messageID
        )
    }

    public mutating func consume(
        _ event: AgentStreamEvent
    ) throws {
        switch event {
        case .messagedelta(let block):
            append(
                block
            )

        case .call(let functionCall):
            partial.metadata[Self.callKey] = nil
            partial.functionCalls.append(
                functionCall
            )
            append(
                .call(functionCall)
            )

        case .result(let result):
            append(
                .result(result)
            )

        case .completed(let response):
            completedResponse = response

        case .progress(let progress):
            note(progress)
        }
    }

    /// Kept in the partial response's metadata: shown while the response is
    /// in flight, gone with it.
    public static let thinkingKey = "thinking"
    public static let callKey = "call_in_progress"
    /// Characters of thinking kept: the newest, which is what a reader follows.
    static let thinkingLimit = 4_000

    private mutating func note(
        _ progress: AgentStreamProgress
    ) {
        switch progress {
        case .thinking(let text):
            let whole = (partial.metadata[Self.thinkingKey] ?? "") + text
            partial.metadata[Self.thinkingKey] = String(whole.suffix(Self.thinkingLimit))

        case .call(let name, let characters):
            partial.metadata[Self.callKey] = "\(name) · \(characters) characters"
        }
    }

    private mutating func append(
        _ block: MessageContentBlock
    ) {
        guard case .text(let incomingText) = block,
              let last = partial.blocks.last,
              case .text(let existingText) = last
        else {
            partial.blocks.append(
                block
            )
            return
        }

        partial.blocks.removeLast()
        partial.blocks.append(
            .text(existingText + incomingText)
        )
    }
}
