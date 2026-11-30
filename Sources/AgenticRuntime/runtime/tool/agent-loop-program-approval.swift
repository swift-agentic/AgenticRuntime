import Agentic
import Foundation
import Primitives

/// A program the model calls can stop on an approval inside it (a Loa page's `shell.run`).
/// The run pauses on that approval as it does for a native call; the owner's decision
/// resumes the program from its checkpoint, and the program's result answers the model's
/// call. The model never sees a half-run program.
extension AgentLoop {
    /// Pauses the run when `response` is a program record suspended on an approval; nil
    /// for anything else.
    func suspendForProgramApproval(
        _ response: FunctionCall.Response,
        for functionCall: FunctionCall,
        checkpoint: inout AgentExecutor.Checkpoint
    ) async throws -> AgentExecutor.Result? {
        guard let record = try? JSONCoding.default.decode(ProgramExecutionRecord.self, from: response.output),
              record.outcome == .suspended,
              let program = record.checkpoint,
              let pending = program.suspension.pendingApproval
        else {
            return nil
        }

        suspendToolBatch(
            for: functionCall,
            disposition: .suspended_for_approval,
            on: &checkpoint
        )
        checkpoint.suspend(
            .approval(
                pending,
                metadata: [
                    "program": functionCall.name,
                    "programCallID": functionCall.id,
                ]
            )
        )
        checkpoint.suspendedProgram = AgentSuspendedProgram(
            call: functionCall.reference,
            checkpoint: program
        )
        try await appendRunEvent(
            .init(
                kind: .pending_approval,
                iteration: checkpoint.state.iteration,
                callID: functionCall.id,
                toolName: functionCall.name,
                summary: "\(pending.functionCall.name) in \(functionCall.name): \(pending.preflight.summary)"
            ),
            to: &checkpoint
        )
        try await saveCheckpoint(&checkpoint)
        return try suspendedResult(from: checkpoint)
    }

    /// Resumes the suspended program with the owner's decision and answers the model's
    /// call with its result; a further approval in the same program pauses again.
    func resumeProgramApproval(
        _ checkpoint: AgentExecutor.Checkpoint,
        suspended: AgentSuspendedProgram,
        decision: ApprovalDecision,
        metadata: [String: String]
    ) async throws -> AgentExecutor.Result {
        var checkpoint = checkpoint
        let pending = checkpoint.resolvedSuspension?.pendingApproval
        let approved = decision.isApproved
        try await appendRunEvent(
            .init(
                kind: approved ? .tool_approved : .tool_denied,
                iteration: checkpoint.state.iteration,
                callID: suspended.call.id,
                toolName: pending?.functionCall.name ?? suspended.call.name,
                summary: metadata["summary"] ?? (approved ? "approved in \(suspended.call.name)" : "not approved in \(suspended.call.name)")
            ),
            to: &checkpoint
        )
        checkpoint.suspendedProgram = nil
        checkpoint.clearSuspension()
        checkpoint.phase = .processing_tool_calls
        try await saveCheckpoint(&checkpoint)

        let functionCall = FunctionCall(
            id: suspended.call.id,
            name: suspended.call.name,
            input: .object([:])
        )
        guard let binding = await inventory.program(suspended.checkpoint.programIdentifier) else {
            throw ProgramExecutionError.bindingUnavailable(suspended.checkpoint.programIdentifier)
        }
        let dispatcher = await modelDispatcher(sessionID: checkpoint.id)

        let record: ProgramExecutionRecord
        do {
            record = try await binding.resume(
                from: suspended.checkpoint,
                interaction: .init(
                    requestID: suspended.checkpoint.suspension.id,
                    sessionID: suspended.checkpoint.sessionID,
                    resolution: .approval(decision),
                    metadata: metadata
                ),
                services: dispatcher.services
            )
        } catch let asked as AccessAsked {
            suspendToolBatch(
                for: functionCall,
                disposition: .suspended_for_workspace_access,
                on: &checkpoint
            )
            return try await suspendForWorkspaceAccess(
                asked.request,
                functionCall: functionCall,
                checkpoint: &checkpoint
            )
        }

        let response = FunctionCall.Response(
            call: suspended.call,
            output: try JSONCoding.default.value(record),
            isError: record.outcome != .succeeded,
            text: record.modelText
        )
        if let paused = try await suspendForProgramApproval(response, for: functionCall, checkpoint: &checkpoint) {
            return paused
        }

        try await appendToolResult(
            response,
            for: functionCall,
            disposition: response.isError ? .failed_execution : .executed,
            to: &checkpoint,
            summary: Self.capabilitySummary(response, name: functionCall.name)
        )
        try await saveCheckpoint(&checkpoint)
        return try await runLoop(from: checkpoint)
    }
}
