import Agentic
import Primitives

extension AgentLoop {
    func applyNativeSemanticInvocations(
        _ invocations: [ModelSemanticInvocationResult],
        to checkpoint: inout AgentExecutor.Checkpoint
    ) async throws {
        for invocation in invocations {
            let response = AgentResponse(
                message: Message(
                    role: .assistant,
                    content: MessageContent(blocks: [.call(invocation.call)])
                ),
                stopReason: .tool_use
            )
            checkpoint.state.messages.append(response.message)
            checkpoint.lastResponse = response
            storeToolBatch(AgentToolUseBatch(response: response), to: &checkpoint)
            try await recordMessage(response.message)
            try await recordFunctionCall(invocation.call)
            try await appendToolResult(
                invocation.result,
                for: invocation.call,
                disposition: invocation.result.isError ? .failed_execution : .executed,
                to: &checkpoint,
                summary: Self.capabilitySummary(invocation.result, name: invocation.call.name)
            )
            finishToolBatch(on: &checkpoint)
        }
    }

    func applyNativeToolInvocations(
        _ invocations: [ToolInvocation.Result],
        to checkpoint: inout AgentExecutor.Checkpoint
    ) async throws {
        for invocation in invocations {
            guard let result = invocation.execution?.result else {
                continue
            }

            let call = try makeFunctionCall(
                for: invocation.review.invocation
            )
            let response = AgentResponse(
                message: Message(
                    role: .assistant,
                    content: MessageContent(
                        blocks: [
                            .call(
                                call
                            ),
                        ]
                    )
                ),
                stopReason: .tool_use
            )

            checkpoint.state.messages.append(
                response.message
            )
            checkpoint.lastResponse = response
            storeToolBatch(
                AgentToolUseBatch(
                    response: response
                ),
                to: &checkpoint
            )

            try await recordMessage(
                response.message
            )

            try await appendRunEvent(
                .init(
                    kind: .assistant_response,
                    iteration: checkpoint.state.iteration,
                    messageID: response.message.id,
                    summary: AgentStopReason.tool_use.rawValue
                ),
                to: &checkpoint
            )

            try await recordFunctionCall(
                call
            )

            markToolPreflight(
                invocation.review.preflight,
                for: call,
                on: &checkpoint
            )

            try await appendRunEvent(
                .init(
                    kind: .tool_preflight,
                    iteration: checkpoint.state.iteration,
                    callID: call.id,
                    toolName: call.name,
                    summary: invocation.review.preflight.summary
                ),
                to: &checkpoint
            )

            let disposition: AgentToolUseDisposition
            let summary: String

            switch invocation.decision {
            case .approved:
                disposition = result.isError
                    ? .failed_execution
                    : .executed
                summary = result.isError
                    ? "native tool execution failed"
                    : "native tool executed"

                try await appendRunEvent(
                    .init(
                        kind: .tool_approved,
                        iteration: checkpoint.state.iteration,
                        callID: call.id,
                        toolName: call.name,
                        summary: "approved"
                    ),
                    to: &checkpoint
                )

            case .denied:
                disposition = .skipped_after_denial
                summary = "native tool denied"

                try await appendRunEvent(
                    .init(
                        kind: .tool_denied,
                        iteration: checkpoint.state.iteration,
                        callID: call.id,
                        toolName: call.name,
                        summary: summary
                    ),
                    to: &checkpoint
                )

            case .skipped:
                disposition = .skipped_by_user
                summary = "native tool skipped"

                try await appendRunEvent(
                    .init(
                        kind: .tool_skipped,
                        iteration: checkpoint.state.iteration,
                        callID: call.id,
                        toolName: call.name,
                        summary: summary
                    ),
                    to: &checkpoint
                )

            case .needs_human,
                 .deferred:
                continue
            }

            try await appendToolResult(
                result,
                for: call,
                disposition: disposition,
                presentation: invocation.execution?.presentation,
                to: &checkpoint,
                summary: summary
            )

            finishToolBatch(
                on: &checkpoint
            )
        }
    }

    func suspendForNativeApproval(
        _ review: ToolInvocation.Review,
        invocations: [ToolInvocation.Result],
        semanticInvocations: [ModelSemanticInvocationResult],
        checkpoint: inout AgentExecutor.Checkpoint
    ) async throws {
        checkpoint.state.iteration += 1

        try await applyNativeToolInvocations(
            invocations,
            to: &checkpoint
        )
        try await applyNativeSemanticInvocations(
            semanticInvocations,
            to: &checkpoint
        )

        let call = try makeFunctionCall(
            for: review.invocation
        )

        let response = AgentResponse(
            message: Message(
                role: .assistant,
                content: MessageContent(
                    blocks: [
                        .call(
                            call
                        ),
                    ]
                )
            ),
            stopReason: .tool_use
        )
        let pendingApproval = PendingApproval(
            functionCall: call,
            preflight: review.preflight,
            requirement: review.requirement,
            preparedOperation: review.preparedOperation
        )

        checkpoint.state.messages.append(
            response.message
        )
        checkpoint.lastResponse = response
        checkpoint.partialResponse = nil

        storeToolBatch(
            AgentToolUseBatch(
                response: response
            ),
            to: &checkpoint
        )

        markToolPreflight(
            review.preflight,
            for: call,
            on: &checkpoint
        )

        suspendToolBatch(
            for: call,
            disposition: .suspended_for_approval,
            on: &checkpoint
        )

        checkpoint.suspend(
            .approval(
                pendingApproval
            )
        )

        try await recordMessage(
            response.message
        )
        try await recordFunctionCall(
            call
        )

        try await appendRunEvent(
            .init(
                kind: .assistant_response,
                iteration: checkpoint.state.iteration,
                messageID: response.message.id,
                summary: AgentStopReason.tool_use.rawValue
            ),
            to: &checkpoint
        )

        try await appendRunEvent(
            .init(
                kind: .tool_preflight,
                iteration: checkpoint.state.iteration,
                callID: call.id,
                toolName: call.name,
                summary: review.preflight.summary
            ),
            to: &checkpoint
        )

        try await appendRunEvent(
            .init(
                kind: .pending_approval,
                iteration: checkpoint.state.iteration,
                callID: call.id,
                toolName: call.name,
                summary: review.preflight.summary
            ),
            to: &checkpoint
        )

        try await saveCheckpoint(
            &checkpoint
        )
    }

    func makeFunctionCall(
        for invocation: ToolInvocation
    ) throws -> FunctionCall {
        var input: [String: JSONValue] = [
            "arguments": invocation.arguments,
        ]

        if let execution = invocation.execution {
            input["execution"] = try JSONValue.encoding(
                execution
            )
        }

        return FunctionCall(
            id: invocation.id,
            name: invocation.tool.rawValue,
            input: .object(input)
        )
    }

    func finishNativeCapabilityBoundary(
        invocations: [ToolInvocation.Result],
        semanticInvocations: [ModelSemanticInvocationResult],
        checkpoint: inout AgentExecutor.Checkpoint
    ) async throws {
        checkpoint.state.iteration += 1

        try await applyNativeToolInvocations(
            invocations,
            to: &checkpoint
        )
        try await applyNativeSemanticInvocations(
            semanticInvocations,
            to: &checkpoint
        )

        checkpoint.partialResponse = nil
        checkpoint.lastResponse = nil
        checkpoint.clearSuspension()
        checkpoint.phase = .ready_for_model

        try await saveCheckpoint(
            &checkpoint
        )
    }
}
