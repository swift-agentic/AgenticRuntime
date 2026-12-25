import TestFlows

@main
enum AgenticProgramRuntimeFlowTestMain {
    static func main() async {
        await TestFlowCLI.run(AgenticProgramRuntimeFlowSuite.suite)
    }
}

enum AgenticProgramRuntimeFlowSuite {
    static let suite = TestSuite("agentic-program-runtime", title: "Agentic program runtime flow tests", tests: [
        Test(
            "usage-absorption-cost-tracker",
            tags: ["runtime", "usage", "pricing", "tokens", "migration"]
        ) {
            try AgenticProgramRuntimeFlowTesting.runUsageAbsorptionCostTracker()
        },
        Test(
            "request-input-estimation",
            tags: ["runtime", "context", "pricing", "input-estimation"]
        ) {
            try AgenticProgramRuntimeFlowTesting.runRequestInputEstimation()
        },
        Test(
            "instruction-selection",
            tags: ["runtime", "instructions", "catalog", "selection"]
        ) {
            try AgenticProgramRuntimeFlowTesting.runInstructionSelection()
        },
        Test(
            "context-inference-preparation",
            tags: ["runtime", "context", "inference", "budget", "token-estimation"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runContextInferencePreparation()
        },
        Test(
            "context-evidence-resolution",
            tags: ["runtime", "context", "evidence", "session", "authorization"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runContextEvidenceResolution()
        },
        Test(
            "context-invocation-audit",
            tags: ["runtime", "context", "inference", "audit", "usage"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runContextInvocationAudit()
        },
        Test(
            "context-allocator-roles",
            tags: ["runtime", "context", "allocator", "roles", "models"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runContextAllocatorRoles()
        },
        Test(
            "context-dynamic-mode",
            tags: ["runtime", "context", "dynamic", "history", "checkpoint"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runContextDynamicMode()
        },
        Test(
            "context-usage",
            tags: ["runtime", "context", "usage", "cost"]
        ) {
            try AgenticProgramRuntimeFlowTesting.runContextUsage()
        },
        Test(
            "checkpoint-snapshot",
            tags: ["runtime", "history", "checkpoint", "persistence"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runCheckpointSnapshot()
        },
        Test(
            "live-pricing-cache",
            tags: ["runtime", "pricing", "cache", "offline"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runLivePricingCache()
        },
        Test(
            "core-schemas",
            tags: ["runtime", "context", "capabilities", "schemas"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runCoreSchemas()
        },
        Test(
            "run-log",
            tags: ["runtime", "log", "persistence", "history"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runRunLog()
        },
        Test(
            "undeclared-capabilities",
            tags: ["runtime", "capabilities", "discovery", "cache"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runUndeclaredCapabilities()
        },
        Test(
            "compaction-payback",
            tags: ["runtime", "context", "compaction", "cache"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runCompactionPayback()
        },
        Test(
            "deferred-call",
            tags: ["runtime", "approval", "intents"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runDeferredCall()
        },
        Test(
            "deferral-fallback",
            tags: ["runtime", "approval", "intents"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runDeferralFallback()
        },
        Test(
            "result-budget",
            tags: ["runtime", "context", "log", "results"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runResultBudget()
        },
        Test(
            "malformed-arguments",
            tags: ["runtime", "tools"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runMalformedArguments()
        },
        Test(
            "delegated-staged-note",
            tags: ["runtime", "delegation", "mutations"]
        ) {
            try AgenticProgramRuntimeFlowTesting.runDelegatedStagedNote()
        },
        Test(
            "context-compaction-projection",
            tags: ["runtime", "context", "compaction", "canonical"]
        ) {
            try AgenticProgramRuntimeFlowTesting.runContextCompactionProjection()
        },
        Test("invocation-trace-projection", tags: ["runtime", "trace", "provenance"]) {
            try AgenticProgramRuntimeFlowTesting.runInvocationTraceProjection()
        },
        Test("invocation-boundary-continuity", tags: ["runtime", "provenance", "resume"]) {
            try AgenticProgramRuntimeFlowTesting.runInvocationBoundaryContinuity()
        },
        Test("invocation-provenance-contract", tags: ["runtime", "provenance"]) {
            try AgenticProgramRuntimeFlowTesting.runInvocationProvenanceContract()
        },
        Test("execution-trace-projection", tags: ["runtime", "trace", "tree"]) {
            try AgenticProgramRuntimeFlowTesting.runExecutionTraceProjection()
        },
        Test("execution-trace-difference", tags: ["runtime", "trace", "difference"]) {
            try AgenticProgramRuntimeFlowTesting.runExecutionTraceDifference()
        },
        Test("tool-observation-history", tags: ["runtime", "observations", "persistence"]) {
            try AgenticProgramRuntimeFlowTesting.runToolObservationHistory()
        },
        Test("tool-source-impact", tags: ["runtime", "tools", "source-impact", "approval"]) {
            try AgenticProgramRuntimeFlowTesting.runToolSourceImpact()
        },
        Test(
            "agent-capability-state",
            tags: [
                "agentic-runtime",
                "agent",
                "capabilities",
                "availability",
                "visibility",
                "discovery",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runAgentCapabilityState()
        },
        Test(
            "agent-realization",
            tags: [
                "agentic-runtime",
                "agent",
                "realization",
                "capabilities",
                "installation",
                "model-selection",
                "visibility",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runAgentRealization()
        },
        Test(
            "context-ambient-grant",
            tags: ["agentic-runtime", "agent", "realization", "context"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runContextAmbientGrant()
        },
        Test(
            "context-entry-message",
            tags: ["agentic-runtime", "context", "instructions"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runContextEntryMessage()
        },
        Test(
            "inference-installation",
            tags: ["agentic-runtime", "inference", "installation", "execution", "realization"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runInferenceInstallation()
        },
        Test(
            "agent-owned-capability-inventory-live-mutation",
            tags: ["agentic-runtime", "agent", "capabilities", "live", "installation"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runLiveCapabilityInventory()
        },
        Test(
            "capability-dispatch",
            tags: ["agentic-runtime", "capabilities", "inference", "authorization"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runCapabilityDispatch()
        },
        Test(
            "capability-contract-alignment",
            tags: ["agentic-runtime", "capabilities", "typed", "contract"]
        ) {
            try AgenticProgramRuntimeFlowTesting.runCapabilityContractAlignment()
        },
        Test(
            "model-capability-projection",
            tags: ["agentic-runtime", "capabilities", "projection", "model"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runModelCapabilityProjection()
        },
        Test(
            "runtime-diagnostics",
            tags: [
                "agentic-runtime",
                "diagnostics",
                "capabilities",
                "installation",
                "visibility",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runRuntimeDiagnostics()
        },
        Test(
            "capability-exposure",
            tags: ["agentic-runtime", "capabilities", "exposure", "projection"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runCapabilityExposure()
        },
        Test(
            "agent-delegation-admission",
            tags: ["agentic-runtime", "delegation", "lineage", "authority", "limits"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runAgentDelegationAdmission()
        },
        Test(
            "steering",
            tags: ["agentic-runtime", "steering", "control"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runSteering()
        },
        Test(
            "context-change-event",
            tags: ["agentic-runtime", "context", "history"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runContextChangeEvent()
        },
        Test(
            "context-pause-and-compaction",
            tags: ["agentic-runtime", "context", "compaction"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runContextPauseAndCompaction()
        },
        Test(
            "agent-delegation-execution",
            tags: ["agentic-runtime", "delegation", "execution", "lineage"]
        ) {
            try await AgenticProgramRuntimeFlowTesting.runAgentDelegationExecution()
        },
        Test(
            "agent-invocation",
            tags: [
                "agentic-runtime",
                "agent",
                "invocation",
                "model-selection",
                "capabilities",
                "visibility",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runAgentInvocation()
        },
        Test(
            "application-purpose-model-selection",
            tags: [
                "agentic-runtime",
                "agent",
                "delegation",
                "model-selection",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runApplicationPurposeModelSelection()
        },
        Test(
            "agent-authored-visible-capabilities-survive-runtime-launch",
            tags: [
                "agentic-runtime",
                "agent",
                "mode",
                "capabilities",
                "visibility",
                "launch",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runAuthoredVisibleCapabilitiesSurviveLaunch()
        },
        Test(
            "program-execution-record",
            tags: [
                "agentic-runtime",
                "program",
                "execution",
                "trace",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runProgramExecutionRecord()
        },
        Test(
            "program-execution-failure-record",
            tags: [
                "agentic-runtime",
                "program",
                "execution",
                "failure",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runProgramExecutionFailureRecord()
        },
        Test(
            "program-inference-execution-record",
            tags: [
                "agentic-runtime",
                "program",
                "inference",
                "realization",
                "usage",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runProgramInferenceExecutionRecord()
        },
        Test(
            "program-inference-failure-recovery-evidence",
            tags: [
                "agentic-runtime",
                "program",
                "inference",
                "failure",
                "recovery",
                "handling",
                "trace",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runProgramInferenceFailureRecoveryEvidence()
        },
        Test(
            "model-invocation-transport",
            tags: [
                "agentic-runtime",
                "model",
                "invocation",
                "selection",
                "context",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runModelInvocationTransport()
        },
        Test(
            "model-invocation-streaming-completion",
            tags: [
                "agentic-runtime",
                "model",
                "invocation",
                "streaming",
                "completion",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runModelInvocationStreamingCompletion()
        },
        Test(
            "runtime-services-composition",
            tags: [
                "agentic-runtime",
                "services",
                "model",
                "program",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runRuntimeServicesComposition()
        },
        Test(
            "mode-model-selection-propagation",
            tags: [
                "agentic-runtime",
                "mode",
                "model",
                "selection",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runModeModelSelectionPropagation()
        },
        Test(
            "runtime-services-recording-propagation",
            tags: [
                "agentic-runtime",
                "services",
                "recording",
                "events",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runRuntimeServicesRecordingPropagation()
        },
        Test(
            "application-program-installation",
            tags: [
                "agentic-runtime",
                "application",
                "program",
                "registry",
                "execution",
                "realization",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runApplicationProgramInstallation()
        },
        Test(
            "application-installation-composition",
            tags: [
                "agentic-runtime",
                "application",
                "installation",
                "composition",
                "tool",
                "program",
                "agent",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runApplicationInstallationComposition()
        },
        Test(
            "application-catalog-installation",
            tags: [
                "agentic-runtime",
                "application",
                "installation",
                "catalog",
                "domain",
                "linker",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runApplicationCatalogInstallation()
        },
        Test(
            "application-gateway-availability",
            tags: [
                "agentic-runtime",
                "application",
                "model",
                "gateway",
                "availability",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runApplicationGatewayAvailability()
        },
        Test(
            "program-governed-tool-execution",
            tags: [
                "agentic-runtime",
                "program",
                "tool",
                "governance",
                "preflight",
                "policy",
                "approval",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runProgramGovernedToolExecution()
        },
        Test(
            "program-user-input-resume",
            tags: [
                "agentic-runtime",
                "program",
                "user-input",
                "suspension",
                "resume",
                "replay",
                "checkpoint",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runProgramUserInputResume()
        },
        Test(
            "program-approval-resume-replay",
            tags: [
                "agentic-runtime",
                "program",
                "approval",
                "suspension",
                "resume",
                "replay",
                "checkpoint",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runProgramApprovalResumeReplay()
        },
        Test(
            "tool-observe-recovery",
            tags: [
                "agentic-runtime",
                "tool",
                "recovery",
                "observe",
                "retry",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runObserveToolRecovery()
        },
        Test(
            "tool-mutation-recovery",
            tags: [
                "agentic-runtime",
                "tool",
                "recovery",
                "mutation",
                "reconciliation",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runMutationToolRecovery()
        },
        Test(
            "tool-classification-propagation",
            tags: [
                "agentic-runtime",
                "tool",
                "recovery",
                "classification",
                "propagation",
                "program",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runToolClassificationPropagation()
        },
        Test(
            "workspace-access-lease-activation",
            tags: [
                "agentic-runtime",
                "workspace",
                "path-grant",
                "prepared-operation",
                "lease",
                "turn",
                "session",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runWorkspaceAccessLeaseActivation()
        },
        Test(
            "settings-frame",
            tags: [
                "agentic-runtime",
                "settings",
                "frame",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runSettingsFrame()
        },
        Test(
            "settings-template",
            tags: [
                "agentic-runtime",
                "settings",
                "frame",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runSettingsTemplate()
        },
        Test(
            "settings-schema",
            tags: [
                "agentic-runtime",
                "settings",
                "frame",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runSettingsSchema()
        },
        Test(
            "workspace-session-changes",
            tags: [
                "agentic-runtime",
                "workspace",
                "lease",
                "session",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runWorkspaceSessionChanges()
        },
        Test(
            "program-caught-tool-failure-resume",
            tags: [
                "agentic-runtime",
                "program",
                "tool",
                "replay",
                "recovery",
                "user-input",
                "resume",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runProgramCaughtToolFailureResume()
        },
        Test(
            "program-governed-tool-recovery",
            tags: [
                "agentic-runtime",
                "program",
                "tool",
                "governance",
                "recovery",
                "reconciliation",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runProgramGovernedToolRecovery()
        },
        Test(
            "malformed-clarify-tool-input-recovery",
            tags: [
                "agentic-runtime",
                "tool",
                "decode",
                "recovery",
                "user-input",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runMalformedClarifyToolInputRecovery()
        },
        Test(
            "agent-run-limit-stop",
            tags: [
                "agentic-runtime",
                "run-limit",
                "suspension",
                "interruption",
                "persistence",
            ]
        ) {
            try await AgenticProgramRuntimeFlowTesting
                .runAgentRunLimitStop()
        },
    ])
}

enum AgenticProgramRuntimeFlowTesting {}
