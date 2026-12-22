import Agentic
import AgenticSessions
import Workspace

/// Parent-owned admission state for a tree of Agent invocations.
///
/// This actor reserves *authority*, not execution. A child runner must be
/// launched through the governed Runtime path after admission, and its final
/// outcome must settle the reservation. Pending or suspended children stay
/// active. No model input can construct or select a parent origin here.
public actor AgentDelegation {
    public struct Session: Sendable, Codable, Hashable {
        public let id: String
        public let agent: AgentIdentifier
        public let parentSessionID: String?
        public let depth: Int

        public init(
            id: String,
            agent: AgentIdentifier,
            parentSessionID: String?,
            depth: Int
        ) {
            self.id = id
            self.agent = agent
            self.parentSessionID = parentSessionID
            self.depth = depth
        }
    }

    public struct Snapshot: Sendable, Codable {
        public let session: Session
        public let phase: AgentExecutor.Phase?
        public let requestedScope: String?
        public let executing: Bool
        public let settled: Bool
        /// The worker's latest published state, while it runs and after:
        /// its iteration, model turns, cost and tool uses.
        public let state: AgentRunStateSnapshot?

        public init(
            session: Session,
            phase: AgentExecutor.Phase?,
            requestedScope: String?,
            executing: Bool,
            settled: Bool,
            state: AgentRunStateSnapshot? = nil
        ) {
            self.session = session
            self.phase = phase
            self.requestedScope = requestedScope
            self.executing = executing
            self.settled = settled
            self.state = state
        }
    }

    /// Feeds a worker's published states back into its entry.
    private struct LiveState: AgentRunStateSink {
        let delegation: AgentDelegation

        func publish(_ snapshot: AgentRunStateSnapshot) async {
            await delegation.record(snapshot)
        }
    }

    public enum Failure: Error, Sendable {
        case unknownSession(String)
        case duplicateSession(String)
        case settledSession(String)
        case disabled(AgentIdentifier)
        case notInstalled(AgentIdentifier)
        case notAvailable(AgentIdentifier)
        case notAllowed(AgentIdentifier)
        case reentry(AgentIdentifier)
        case depthExceeded(AgentIdentifier)
        case childLimitExceeded(AgentIdentifier)
        case descendantLimitExceeded(AgentIdentifier)
        case concurrencyLimitExceeded(AgentIdentifier)
        case activeDescendants(String)
        case nonterminalResult(String)
        case executionAlreadyStarted(String)
        case executionInProgress(String)
        case executionNotStarted(String)
        case resultIdentityMismatch(expected: String, actual: String)
        case rootSessionNotWorker(String)
        case workerNotTerminal(String)
    }

    private struct Entry: Sendable {
        let session: Session
        let realization: AgentRealization
        let capabilities: AgentCapabilityState
        var settled: Bool
        var executor: AgentExecutor? = nil
        var executing: Bool = false
        var latestResult: AgentExecutor.Result? = nil
        var requestedScope: String? = nil
        var responseFormat: AgentResponseFormat? = nil
        var mutationsWithdrawn: Bool = false
        var liveState: AgentRunStateSnapshot? = nil
    }

    private let runtime: AgenticRuntime
    private let installed: InstalledCapabilities
    public typealias ToolingFactory = @Sendable (
        Session, AgentRequest, RuntimeServices.Tooling
    ) async throws -> RuntimeServices.Tooling
    private var childToolingFactory: ToolingFactory?
    private let childRunLimits: AgentRunLimits?
    private var entries: [String: Entry]

    /// The root's live capability state should be the same state held by its
    /// AgentExecutor. Runtime composition is responsible for sharing that actor.
    public init(
        runtime: AgenticRuntime,
        root: AgentIdentifier,
        sessionID: String,
        capabilityState: AgentCapabilityState,
        childToolingFactory: ToolingFactory? = nil,
        childRunLimits: AgentRunLimits? = nil
    ) throws {
        let realization = try runtime.realizeAgent(identifiedBy: root)
        let session = Session(
            id: sessionID,
            agent: root,
            parentSessionID: nil,
            depth: 0
        )
        self.runtime = runtime
        self.childToolingFactory = childToolingFactory
        self.childRunLimits = childRunLimits
        installed = runtime.installed
        entries = [
            sessionID: Entry(
                session: session,
                realization: realization,
                capabilities: capabilityState,
                settled: false
            )
        ]
    }

    func record(_ state: AgentRunStateSnapshot) {
        entries[state.sessionID]?.liveState = state
    }

    public func session(_ id: String) -> Session? {
        entries[id]?.session
    }

    public func latestResult(_ id: String) -> AgentExecutor.Result? {
        entries[id]?.latestResult
    }

    /// Retains the exact output contract from the admitted child request.
    /// It is not recomputed from mutable capabilities during resumption.
    func responseFormat(for sessionID: String) -> AgentResponseFormat? {
        entries[sessionID]?.responseFormat
    }

    /// One report-only repair for a completed child whose final answer did
    /// not satisfy its output contract: the child's own model, its
    /// transcript and the failure, with no tools, so no work is repeated.
    @_spi(Testing) public func repairReport(
        _ child: AgentExecutor.Result,
        contract: AgentOutputContract,
        failure: AgentOutputFailure
    ) async throws -> AgentStructuredAnswer {
        guard let executor = entries[child.sessionID]?.executor else {
            throw Failure.unknownSession(child.sessionID)
        }
        let model = executor.model
        var messages = child.state.messages
        messages.append(Message(role: .user, text: contract.repairInstruction(for: failure)))
        let repaired = try await model.invoker.buffered(AgentModelInvocation(
            request: AgentRequest(
                messages: messages,
                responseFormat: .jsonschema(contract.schema),
                metadata: ["delegation.repair": "report"]
            ),
            selection: model.selection
        ))
        let answer = Result { () throws(AgentOutputFailure) -> AgentStructuredAnswer in
            try contract.parse(repaired.response.message.content.text)
        }
        try await recordRepair(
            of: child,
            failure: failure,
            repaired: repaired,
            outcome: answer,
            recording: executor.recording
        )
        return try answer.get()
    }

    /// The repair belongs to the child's run: its message, outcome and cost
    /// go to the child's sinks like any other model call of that run.
    private func recordRepair(
        of child: AgentExecutor.Result,
        failure: AgentOutputFailure,
        repaired: AgentModelInvocation.Result,
        outcome: Result<AgentStructuredAnswer, AgentOutputFailure>,
        recording: RuntimeServices.Recording
    ) async throws {
        let iteration = child.state.iteration
        var events: [Run.Event.State] = []
        switch outcome {
        case .success:
            events.append(.init(kind: .output_repaired, iteration: iteration,
                                summary: "report repaired after: \(failure)"))
        case .failure(let again):
            events.append(.init(kind: .output_repaired, iteration: iteration,
                                summary: "report repair failed: \(again) (first: \(failure))"))
        }
        if let record = recording.costTracker?.actualRecord(
            existing: entries[child.sessionID]?.liveState?.costRecord ?? child.costRecord,
            response: repaired.response,
            route: repaired.route,
            sessionID: child.sessionID,
            turnIndex: iteration + 1
        ), let actual = record.actual {
            // The run's usage includes the repair, as the provider bills it.
            entries[child.sessionID]?.liveState?.costRecord = record
            var summary = "actual cost (report repair) status=\(actual.status.rawValue)"
            if let amount = actual.amount {
                summary += " amount=\(amount.currencyCode) \(amount.majorUnitsApproximation)"
            }
            summary += " tokens=\(actual.usage.totalKnownTokens)"
            if let model = record.model { summary += " model=\(model)" }
            events.append(.init(kind: .cost_actual, iteration: iteration,
                                messageID: repaired.response.message.id, summary: summary))
        }
        for sink in recording.eventSinks {
            try await sink.recordMessage(repaired.response.message)
            for event in events {
                try await sink.record(.state(event))
            }
        }
    }

    public func sessions() -> [Session] {
        entries.values.map(\.session).sorted { $0.id < $1.id }
    }

    public func snapshots() -> [Snapshot] {
        entries.values.map { entry in
            .init(
                session: entry.session,
                phase: entry.latestResult?.phase,
                requestedScope: entry.requestedScope,
                executing: entry.executing,
                settled: entry.settled,
                state: entry.liveState
            )
        }.sorted { $0.session.id < $1.session.id }
    }

    public func configureChildTooling(_ factory: ToolingFactory?) {
        childToolingFactory = factory
    }

    /// Stop descendants when the owning root is interrupted or superseded.
    public func interruptDescendants(
        of parentID: String,
        mode: Run.Interruption.Mode,
        reason: String?
    ) async {
        let active = entries.values.compactMap { entry -> AgentExecutor? in
            guard !entry.settled,
                  isDescendant(entry.session, of: parentID) else {
                return nil
            }
            return entry.executor
        }
        await withTaskGroup(of: Void.self) { group in
            for executor in active {
                group.addTask {
                    await executor.requestInterruption(mode, reason: reason)
                }
            }
        }
    }

    /// Trusted owner control for one admitted worker. A running worker receives
    /// an interruption request; a suspended worker is checkpoint-interrupted
    /// immediately. Neither path affects siblings.
    @discardableResult
    public func interruptWorker(
        _ sessionID: String,
        mode: Run.Interruption.Mode,
        reason: String? = nil
    ) async throws -> AgentExecutor.Result? {
        guard let entry = entries[sessionID] else {
            throw Failure.unknownSession(sessionID)
        }
        guard entry.session.parentSessionID != nil else {
            throw Failure.rootSessionNotWorker(sessionID)
        }
        guard !entry.settled else {
            throw Failure.settledSession(sessionID)
        }
        guard let executor = entry.executor else {
            throw Failure.executionNotStarted(sessionID)
        }
        guard !entries.values.contains(where: {
            !$0.settled && isDescendant($0.session, of: sessionID)
        }) else {
            throw Failure.activeDescendants(sessionID)
        }
        if entry.executing || entry.latestResult == nil {
            await executor.requestInterruption(mode, reason: reason)
            return nil
        }
        return try await perform(sessionID) { executor in
            try await executor.interrupt(
                sessionID: sessionID,
                mode: mode,
                reason: reason
            )
        }
    }

    /// Close only this worker's participant, withdrawing its unpublished edits.
    /// Explicit withdrawal is forbidden during an executing tool operation.
    public func withdrawWorkerMutations(
        of sessionID: String
    ) async throws {
        guard let entry = entries[sessionID] else {
            throw Failure.unknownSession(sessionID)
        }
        guard entry.session.parentSessionID != nil else {
            throw Failure.rootSessionNotWorker(sessionID)
        }
        guard !entry.executing else {
            throw Failure.executionInProgress(sessionID)
        }
        guard entry.settled else {
            throw Failure.workerNotTerminal(sessionID)
        }
        if entry.mutationsWithdrawn { return }
        if let workspace = entry.executor?.tooling.workspace,
           case .coordinated(let participant) = workspace.execution.mutations {
            try await participant.close()
        }
        entries[sessionID]?.mutationsWithdrawn = true
    }

    /// Abort pending worker proposals without affecting other Host sessions.
    public func withdrawWorkerMutations() async {
        for entry in entries.values {
            guard entry.session.parentSessionID != nil,
                  let context = entry.executor?.tooling.workspace else {
                continue
            }
            if case .coordinated(let participant) = context.execution.mutations {
                try? await participant.close()
            }
        }
    }

    /// Atomically reserve a child under the parent's current authority.
    /// Quotas count all admitted children, including completed ones, except
    /// concurrency, which counts only unsettled direct children.
    public func begin(
        _ agent: AgentIdentifier,
        from parentSessionID: String,
        sessionID: String
    ) async throws -> Session {
        guard let observedParent = entries[parentSessionID] else {
            throw Failure.unknownSession(parentSessionID)
        }
        let available = await observedParent.capabilities.snapshot().available

        // Actor reentrancy may have occurred across the await. The complete
        // session tree is checked only after the live snapshot is acquired.
        guard let parent = entries[parentSessionID] else {
            throw Failure.unknownSession(parentSessionID)
        }
        guard !parent.settled else {
            throw Failure.settledSession(parentSessionID)
        }
        guard entries[sessionID] == nil else {
            throw Failure.duplicateSession(sessionID)
        }
        let policy = parent.realization.delegation
        guard policy.enabled else {
            throw Failure.disabled(parent.session.agent)
        }
        guard available.agents.contains(agent) else {
            throw Failure.notAvailable(agent)
        }
        let allowed = installed.catalog.resolve(
            AgentCapabilityScope(agents: policy.allowedAgents)
        ).agents
        guard allowed.contains(agent) else {
            throw Failure.notAllowed(agent)
        }
        guard let binding = installed.agentBinding(agent) else {
            throw Failure.notInstalled(agent)
        }

        let ancestry = try lineage(from: parentSessionID)
        let depth = parent.session.depth + 1
        for ancestor in ancestry {
            let limits = ancestor.realization.delegation.limits
            guard depth - ancestor.session.depth <= limits.depth else {
                throw Failure.depthExceeded(agent)
            }
            let descendants = entries.values.filter {
                isDescendant($0.session, of: ancestor.session.id)
            }.count
            guard descendants < limits.descendants else {
                throw Failure.descendantLimitExceeded(agent)
            }
            switch ancestor.realization.delegation.reentry {
            case .deny_ancestor_definition:
                guard !ancestry.contains(where: { $0.session.agent == agent }) else {
                    throw Failure.reentry(agent)
                }
            case .allow_same_definition(let maxOccurrences):
                let occurrences = ancestry.filter { $0.session.agent == agent }.count
                guard occurrences + 1 <= maxOccurrences else {
                    throw Failure.reentry(agent)
                }
            }
        }

        let direct = entries.values.filter {
            $0.session.parentSessionID == parentSessionID
        }
        guard direct.count < policy.limits.children else {
            throw Failure.childLimitExceeded(agent)
        }
        guard direct.filter({ !$0.settled }).count < policy.limits.concurrentChildren else {
            throw Failure.concurrencyLimitExceeded(agent)
        }

        let session = Session(
            id: sessionID,
            agent: agent,
            parentSessionID: parentSessionID,
            depth: depth
        )
        let child = AgentRealization.materialize(
            definition: binding.definition,
            installed: installed
        )
        entries[sessionID] = Entry(
            session: session,
            realization: child,
            capabilities: child.makeCapabilityState(),
            settled: false
        )
        return session
    }

    /// Settle only a terminal child. The eventual caller must retain the
    /// reservation when the child suspends, awaits approval or is interruptible.
    public func settle(_ result: AgentExecutor.Result) throws {
        let sessionID = result.sessionID
        guard result.isCompleted || result.isFailed || result.isInterrupted else {
            throw Failure.nonterminalResult(sessionID)
        }
        guard var entry = entries[sessionID] else {
            throw Failure.unknownSession(sessionID)
        }
        guard !entry.settled else {
            throw Failure.settledSession(sessionID)
        }
        guard !entry.executing else {
            throw Failure.executionInProgress(sessionID)
        }
        guard !entries.values.contains(where: {
            !$0.settled && isDescendant($0.session, of: sessionID)
        }) else {
            throw Failure.activeDescendants(sessionID)
        }
        entry.settled = true
        entries[sessionID] = entry
    }

    /// Trusted Runtime path: admit, construct, and execute the child using the
    /// exact realization and live capability actor retained by this tree.
    /// The child's runner is retained for subsequent checkpoint resumption.
    /// Suspension and interruption never settle its reservation.
    public func run(
        _ agent: AgentIdentifier,
        request: AgentRequest,
        from parentSessionID: String,
        sessionID: String,
        model: RuntimeServices.Model,
        configuration: AgentExecutor.Configuration = .default,
        tooling: RuntimeServices.Tooling = .init(),
        recording: RuntimeServices.Recording = .init()
    ) async throws -> AgentExecutor.Result {
        let session = try await begin(
            agent,
            from: parentSessionID,
            sessionID: sessionID
        )
        guard var entry = entries[session.id] else {
            throw Failure.unknownSession(session.id)
        }
        let childTooling: RuntimeServices.Tooling
        do {
            childTooling = try await childToolingFactory?(
                session, request, tooling
            ) ?? tooling
        } catch {
            entries.removeValue(forKey: session.id)
            throw error
        }
        entry.requestedScope = request.metadata["worker_scope_path"]
        entry.responseFormat = request.responseFormat
        // A child records into its parent's session log under its own run,
        // linked by a branch entry.
        let logs = recording.eventSinks.compactMap { sink in
            (sink as? Run.Log.Recorder)?.log.recorder(run: session.id)
        }
        for log in logs {
            try await log.recordSessionBranch(
                .init(
                    sessionID: session.id,
                    branch: .init(parentSessionID: parentSessionID)
                )
            )
        }
        var childConfiguration = configuration
        if let childRunLimits {
            childConfiguration.runLimits = childRunLimits
        }
        entry.executor = runtime.makeAgentExecutor(
            realization: entry.realization,
            capabilityState: entry.capabilities,
            model: model,
            configuration: childConfiguration,
            tooling: childTooling,
            delegation: self,
            recording: .init(
                historyStore: recording.historyStore,
                eventSinks: logs,
                // Children keep feeding session history so their compacted
                // context stays retrievable; presentation sinks stay parent-only.
                stateSinks: recording.stateSinks.filter {
                    $0 is Sessions.HistoryStore
                } + [LiveState(delegation: self)],
                costTracker: recording.costTracker
            )
        )
        entries[session.id] = entry
        return try await perform(session.id) { executor in
            try await executor.run(request, sessionID: session.id)
        }
    }

    /// Continue the same admitted child runner rather than starting another
    /// root Agent. The runner owns its checkpoint restoration semantics.
    public func resume(_ sessionID: String) async throws -> AgentExecutor.Result {
        try await perform(sessionID) { executor in
            try await executor.resume(sessionID: sessionID)
        }
    }

    public func resume(
        _ sessionID: String,
        reply: UserInputReply,
        metadata: [String: String] = [:]
    ) async throws -> AgentExecutor.Result {
        try await perform(sessionID) { executor in
            try await executor.resume(
                sessionID: sessionID,
                reply: reply,
                metadata: metadata
            )
        }
    }

    public func resume(
        _ sessionID: String,
        interaction response: Run.Interaction.Response
    ) async throws -> AgentExecutor.Result {
        guard response.sessionID == sessionID else {
            throw Run.Interaction.Error.sessionMismatch(
                expected: sessionID,
                received: response.sessionID
            )
        }
        return try await perform(sessionID) { executor in
            try await executor.resume(interaction: response)
        }
    }

    /// Never allow concurrent calls to execute the same admitted session.
    /// A thrown runner error retains the reservation, since its checkpoint
    /// may still require repair or resumption. No implicit root retry occurs.
    private func perform(
        _ sessionID: String,
        operation: @Sendable (AgentExecutor) async throws -> AgentExecutor.Result
    ) async throws -> AgentExecutor.Result {
        guard var entry = entries[sessionID] else {
            throw Failure.unknownSession(sessionID)
        }
        guard !entry.settled else {
            throw Failure.settledSession(sessionID)
        }
        guard !entry.executing else {
            throw Failure.executionInProgress(sessionID)
        }
        guard let executor = entry.executor else {
            throw Failure.executionNotStarted(sessionID)
        }
        entry.executing = true
        entries[sessionID] = entry
        do {
            let result = try await operation(executor)
            guard result.sessionID == sessionID else {
                throw Failure.resultIdentityMismatch(
                    expected: sessionID,
                    actual: result.sessionID
                )
            }
            guard var current = entries[sessionID] else {
                throw Failure.unknownSession(sessionID)
            }
            current.executing = false
            current.latestResult = result
            entries[sessionID] = current
            if result.isCompleted || result.isFailed || result.isInterrupted {
                try settle(result)
                if result.isFailed || result.isInterrupted {
                    // A stopped/failed worker cannot leave its proposal pending.
                    try? await withdrawWorkerMutations(of: sessionID)
                }
            }
            return result
        } catch {
            if var current = entries[sessionID] {
                current.executing = false
                entries[sessionID] = current
            }
            throw error
        }
    }

    private func lineage(from id: String) throws -> [Entry] {
        var result: [Entry] = []
        var current: String? = id
        while let identifier = current {
            guard let entry = entries[identifier] else {
                throw Failure.unknownSession(identifier)
            }
            result.append(entry)
            current = entry.session.parentSessionID
        }
        return result
    }

    private func isDescendant(_ candidate: Session, of ancestorID: String) -> Bool {
        var current = candidate.parentSessionID
        while let identifier = current {
            if identifier == ancestorID { return true }
            current = entries[identifier]?.session.parentSessionID
        }
        return false
    }
}
