import Agentic
import Foundation

public extension Run.Log {
    /// What a session's model last had before it, for continuing the
    /// session in a new process. Built from the log and its payloads only.
    struct Conversation: Sendable, Hashable {
        /// The history without system messages, ending where a next user
        /// message can follow: every call in it has its result.
        public let messages: [Message]
        /// The session's own runs so far (`<session>-turn-N`): the highest N.
        public let turns: Int

        public static let empty = Self(messages: [], turns: 0)

        public var isEmpty: Bool {
            turns == 0
        }
    }
}

public extension Run.Log.Store {
    /// The session's conversation as its last own run left it: the last
    /// request that run sent, then what the log recorded after it. A
    /// delegated run's entries are not part of it.
    ///
    /// A trailing answer whose calls were never all answered (a run cut
    /// short) is left out, with everything after it: a provider refuses a
    /// call without its result.
    func conversation(
        session: String
    ) throws -> Run.Log.Conversation {
        let entries = try read(session: session).entries
        let prefix = session + "-turn-"
        func turn(_ run: String?) -> Int? {
            guard let run, run.hasPrefix(prefix) else { return nil }
            return Int(run.dropFirst(prefix.count))
        }

        let turns = entries.compactMap { turn($0.run) }.max() ?? 0
        guard let last = entries.lastIndex(where: { entry in
            guard turn(entry.run) != nil, case .request = entry.body else { return false }
            return true
        }), case .request(let stored) = entries[last].body else {
            return .init(messages: [], turns: turns)
        }
        let run = entries[last].run

        var messages = try request(stored, session: session).messages.filter {
            $0.role != .system
        }
        var known = Set(messages.map(\.id))
        for entry in entries[(last + 1)...] where entry.run == run {
            switch entry.body {
            case .message(let stored):
                guard !known.contains(stored.id) else { continue }
                let message = try payload(stored.digest, as: Message.self, session: session)
                guard message.role != .system else { continue }
                known.insert(message.id)
                messages.append(message)
            case .response(let stored):
                let response = try payload(
                    stored.digest,
                    as: FunctionCall.Response.self,
                    session: session
                )
                messages.append(
                    Message(role: .tool, content: .init(blocks: [.result(response)]))
                )
            case .state, .observation, .request, .call, .branch:
                continue
            }
        }
        return .init(messages: Self.answered(messages), turns: turns)
    }

    /// `messages` up to the last point where no call waits for its result.
    private static func answered(
        _ messages: [Message]
    ) -> [Message] {
        var results: Set<String> = []
        for message in messages {
            for case .result(let response) in message.content.blocks {
                results.insert(response.call.id)
            }
        }
        var end = messages.count
        for (index, message) in messages.enumerated() where message.role == .assistant {
            let unanswered = message.content.blocks.contains { block in
                guard case .call(let call) = block else { return false }
                return !results.contains(call.id)
            }
            if unanswered {
                end = index
                break
            }
        }
        // Results of a dropped answer's other calls would follow nothing.
        return Array(messages[..<end])
    }
}
