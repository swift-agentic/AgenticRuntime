import Agentic
import Foundation

extension AgentLoop {
    func performStreamingModelTurn(
        from checkpoint: AgentExecutor.Checkpoint
    ) async throws -> AgentExecutor.Checkpoint {
        var checkpoint = checkpoint

        let turn = try await prepareTurn(
            &checkpoint
        )
        let projection = turn.projection
        let advertisedTools = turn.tools
        let preparedRequest = turn.request

        let turnIndex = checkpoint.state.iteration + 1

        var accumulator = AgentStreamAccumulator(
            messageID: UUID().uuidString
        )
        var checkpointState = AgentStreamCheckpointState()
        let journal = AgentModelToolInvocationJournal()
        var completedResult: AgentModelInvocation.Result?
        // Set once the provider streams: from then on it bills the input,
        // even when the stream never reaches its usage.
        var respondingRoute: AgentModelRoute?
        var routed: AgentModelRoute?

        checkpoint.phase = .receiving_model_response
        checkpoint.partialResponse = accumulator.partial

        try await appendRunEvent(
            .init(
                kind: .model_stream_started,
                iteration: checkpoint.state.iteration,
                messageID: accumulator.partial.messageID,
                summary: "model stream started"
            ),
            to: &checkpoint
        )

        try await saveCheckpoint(
            &checkpoint
        )

        do {
            let invocation = AgentModelInvocation(
                request: preparedRequest,
                selection: model.selection,
                context: try await modelInvocationContext(
                    request: preparedRequest,
                    projection: projection,
                    advertisedTools: advertisedTools,
                    sessionID: checkpoint.id,
                    journal: journal
                )
            )

            for try await invocationEvent in model.invoker.stream(
                invocation
            ) {
                try Task.checkCancellation()

                let event: AgentStreamEvent

                switch invocationEvent {
                case .routed(let result):
                    routed = result.route
                    continue

                case .model(let modelEvent):
                    respondingRoute = routed
                    event = modelEvent

                case .completed(let result):
                    completedResult = result
                    event = .completed(
                        result.response
                    )
                }

                try accumulator.consume(
                    event
                )

                checkpoint.partialResponse = accumulator.partial

                try await recordStreamProgress(
                    event,
                    accumulator: accumulator,
                    checkpoint: &checkpoint,
                    checkpointState: &checkpointState
                )

                checkpoint.touch()
                await publishRunState(
                    checkpoint
                )

                if let interruption = await requestedUrgentInterruption() {
                    try await chargeUnfinishedStream(
                        preparedRequest,
                        route: respondingRoute,
                        to: &checkpoint,
                        turnIndex: turnIndex
                    )
                    try await interruptStreamingTurn(
                        checkpoint: &checkpoint,
                        accumulator: accumulator,
                        request: interruption
                    )
                    return checkpoint
                }

                if checkpointState.shouldSave(
                    event: event,
                    policy: configuration.streamCheckpointPolicy
                ) {
                    try await appendRunEvent(
                        checkpointState.checkpointEvent(
                            accumulator: accumulator,
                            iteration: checkpoint.state.iteration
                        ),
                        to: &checkpoint
                    )

                    try await saveCheckpoint(
                        &checkpoint
                    )

                    checkpointState.markSaved(
                        accumulator: accumulator
                    )
                }
            }

            try Task.checkCancellation()

            guard let completedResult,
                  accumulator.completedResponse != nil
            else {
                throw AgentStreamingError.missingCompletedResponse
            }

            return try await finalizeStreamingModelTurn(
                preparedRequest: preparedRequest,
                result: completedResult,
                checkpoint: checkpoint,
                turnIndex: turnIndex,
                estimatedInput: turn.estimatedInputTokens,
                startedAt: turn.startedAt,
                nativeInvocations: await journal.snapshot(),
                nativeSemanticInvocations: await journal.semanticSnapshot()
            )
        } catch FunctionCallBoundaryError.capabilities_changed {
            try await finishNativeCapabilityBoundary(
                invocations: await journal.snapshot(),
                semanticInvocations: await journal.semanticSnapshot(),
                checkpoint: &checkpoint
            )

            return checkpoint
        } catch FunctionCallResolutionError.needsHumanReview(let review) {
            try await suspendForNativeApproval(
                review,
                invocations: await journal.snapshot(),
                semanticInvocations: await journal.semanticSnapshot(),
                checkpoint: &checkpoint
            )

            return checkpoint
        } catch let pending as RuntimeDelegatedChildSuspension {
            try await suspendNativeDelegatedChild(
                pending,
                invocations: await journal.snapshot(),
                semanticInvocations: await journal.semanticSnapshot(),
                checkpoint: &checkpoint
            )
            return checkpoint
        } catch is CancellationError {
            let interruption =
                await requestedInterruption()
                ?? Run.Interruption(
                    mode: .urgent,
                    reason: "Execution task was cancelled."
                )

            try await chargeUnfinishedStream(
                preparedRequest,
                route: respondingRoute,
                to: &checkpoint,
                turnIndex: turnIndex
            )
            try await interruptStreamingTurn(
                checkpoint: &checkpoint,
                accumulator: accumulator,
                request: interruption
            )

            return checkpoint
        } catch {
            try await chargeUnfinishedStream(
                preparedRequest,
                route: respondingRoute,
                to: &checkpoint,
                turnIndex: turnIndex
            )
            try await failStreamingTurn(
                checkpoint: &checkpoint,
                accumulator: accumulator,
                error: error
            )

            return checkpoint
        }
    }

    private func finalizeStreamingModelTurn(
        preparedRequest: AgentRequest,
        result: AgentModelInvocation.Result,
        checkpoint: AgentExecutor.Checkpoint,
        turnIndex: Int,
        estimatedInput: Int?,
        startedAt: Date,
        nativeInvocations: [ToolInvocation.Result],
        nativeSemanticInvocations: [ModelSemanticInvocationResult]
    ) async throws -> AgentExecutor.Checkpoint {
        var checkpoint = checkpoint
        let response = result.response

        checkpoint.state.iteration += 1

        try await applyNativeToolInvocations(
            nativeInvocations,
            to: &checkpoint
        )
        try await applyNativeSemanticInvocations(
            nativeSemanticInvocations,
            to: &checkpoint
        )

        checkpoint.state.messages.append(
            response.message
        )
        checkpoint.lastResponse = response
        checkpoint.partialResponse = nil
        checkpoint.clearSuspension()

        try await recordMessage(
            response.message
        )

        try await appendRunEvent(
            .init(
                kind: .assistant_response,
                iteration: checkpoint.state.iteration,
                messageID: response.message.id,
                summary: response.stopReason.rawValue
            ),
            to: &checkpoint
        )

        try await recordRoute(result.route, to: &checkpoint)
        await recordInputCalibration(
            estimated: estimatedInput,
            response: response,
            route: result.route
        )
        try await recordCacheMiss(
            request: preparedRequest,
            startedAt: startedAt,
            response: response,
            route: result.route,
            to: &checkpoint
        )
        try await applyProjectedCost(
            for: preparedRequest,
            route: result.route.route,
            to: &checkpoint,
            turnIndex: turnIndex
        )
        try await applyActualCost(
            response: response,
            route: result.route,
            to: &checkpoint,
            turnIndex: turnIndex
        )

        for harnessExtension in extensions {
            try await harnessExtension.didReceive(
                response: response,
                state: checkpoint.state
            )
        }

        let functionCalls = functionCalls(
            in: response.message
        )

        checkpoint.phase = flow.phase(
            after: response,
            calls: functionCalls
        )
        try await recoverEmptyReply(
            response,
            calls: functionCalls,
            route: result.route,
            checkpoint: &checkpoint
        )

        try await saveCheckpoint(
            &checkpoint
        )

        return checkpoint
    }

    /// A stream that ended before its usage still read its input: the
    /// run's usage counts it at the estimate, marked as projected, rather
    /// than leaving out a request the provider bills.
    private func chargeUnfinishedStream(
        _ request: AgentRequest,
        route: AgentModelRoute?,
        to checkpoint: inout AgentExecutor.Checkpoint,
        turnIndex: Int
    ) async throws {
        guard let route, let costTracker = recording.costTracker else { return }
        let projected = costTracker.projectedRecord(
            existing: nil,
            request: request,
            route: route,
            sessionID: checkpoint.id,
            turnIndex: turnIndex
        )
        guard let turn = projected.turns.first else { return }
        let base = checkpoint.costRecord ?? AgentCostRecord(
            sessionID: projected.sessionID,
            model: projected.model,
            metadata: projected.metadata
        )
        let record = base.appendingUnfinishedTurn(turn)
        checkpoint.costRecord = record
        try await appendRunEvent(
            .init(
                kind: .cost_projected,
                iteration: checkpoint.state.iteration,
                summary: costSummary(phase: "projected", record: projected)
                    + " (stream ended before usage)"
            ),
            to: &checkpoint
        )
    }

    private func failStreamingTurn(
        checkpoint: inout AgentExecutor.Checkpoint,
        accumulator: AgentStreamAccumulator,
        error: Error
    ) async throws {
        let failure = AgentRunFailure.modelInvocationFailed(
            error
        )
        checkpoint.phase = .failed
        checkpoint.failure = failure
        checkpoint.partialResponse = accumulator.partial

        try await appendRunEvent(
            .init(
                kind: .model_stream_failed,
                iteration: checkpoint.state.iteration,
                messageID: accumulator.partial.messageID,
                summary: failure.message
            ),
            to: &checkpoint
        )

        try await appendRunEvent(
            .init(
                kind: .run_failed,
                iteration: checkpoint.state.iteration,
                messageID: accumulator.partial.messageID,
                summary: failure.message
            ),
            to: &checkpoint
        )

        try await saveCheckpoint(
            &checkpoint
        )
    }

    private func recordStreamProgress(
        _ event: AgentStreamEvent,
        accumulator: AgentStreamAccumulator,
        checkpoint: inout AgentExecutor.Checkpoint,
        checkpointState: inout AgentStreamCheckpointState
    ) async throws {
        checkpointState.record(
            event
        )

        switch event {
        case .messagedelta, .progress:
            return

        case .call(let functionCall):
            try await appendRunEvent(
                .init(
                    kind: .model_stream_tool_call,
                    iteration: checkpoint.state.iteration,
                    messageID: accumulator.partial.messageID,
                    callID: functionCall.id,
                    toolName: functionCall.name,
                    summary: "streamed tool call"
                ),
                to: &checkpoint
            )

        case .result(let result):
            try await appendRunEvent(
                .init(
                    kind: result.isError ? .tool_error : .tool_result,
                    iteration: checkpoint.state.iteration,
                    messageID: accumulator.partial.messageID,
                    callID: result.call.id,
                    toolName: result.call.name,
                    summary: result.isError
                        ? "streamed tool result error"
                        : "streamed tool result"
                ),
                to: &checkpoint
            )

        case .completed(let response):
            try await appendRunEvent(
                .init(
                    kind: .model_stream_completed,
                    iteration: checkpoint.state.iteration,
                    messageID: response.message.id,
                    summary: response.stopReason.rawValue
                ),
                to: &checkpoint
            )
        }
    }
}

private struct AgentStreamCheckpointState {
    private var eventCount: Int = 0
    private var lastSavedEventCount: Int = 0
    private var characterCount: Int = 0
    private var lastSavedCharacterCount: Int = 0
    private var lastSavedAt: Date = Date()

    mutating func record(
        _ event: AgentStreamEvent
    ) {
        eventCount += 1
        characterCount += characterCount(
            for: event
        )
    }

    func shouldSave(
        event: AgentStreamEvent,
        policy: AgentStreamCheckpointPolicy
    ) -> Bool {
        guard case .messagedelta = event else {
            return false
        }

        let eventDelta = eventCount - lastSavedEventCount
        let characterDelta = characterCount - lastSavedCharacterCount
        let elapsed = Date().timeIntervalSince(
            lastSavedAt
        )

        return eventDelta >= policy.eventInterval
            || characterDelta >= policy.characterInterval
            || elapsed >= policy.minimumSecondsBetweenCheckpoints
    }

    func checkpointEvent(
        accumulator: AgentStreamAccumulator,
        iteration: Int
    ) -> Run.Event.State {
        .init(
            kind: .assistant_delta,
            iteration: iteration,
            messageID: accumulator.partial.messageID,
            summary: "stream checkpoint events=\(eventCount) characters=\(characterCount)"
        )
    }

    mutating func markSaved(
        accumulator: AgentStreamAccumulator
    ) {
        lastSavedEventCount = eventCount
        lastSavedCharacterCount = characterCount
        lastSavedAt = Date()
    }

    private func characterCount(
        for event: AgentStreamEvent
    ) -> Int {
        guard case .messagedelta(let block) = event,
              case .text(let value) = block
        else {
            return 0
        }

        return value.count
    }
}
