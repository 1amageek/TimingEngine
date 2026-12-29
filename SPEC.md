# TimingEngine Specification

[INTERFACES.md](INTERFACES.md) owns the public contracts and
[REQUIREMENTS.md](REQUIREMENTS.md) the required functions.

## Tool and agent responsibility

TimingEngine computes timing and signal-integrity results for the inputs, modes,
corners and limits it is given. Its caller, an agent or a person, chooses design
changes, analysis conditions, retries, tools and acceptance. The package must
remain fully useful to a developer when no agent exists.

| Subject | Caller decides | TimingEngine returns |
|---|---|---|
| Analysis | Design, libraries, constraints, parasitics, modes, corners, analysis kinds | Slack, arrival, required time, paths and effective configuration |
| Timing violation | Which change to try | Kind, endpoint, mode, corner and slack |
| Crosstalk violation | Limits and which change to try | Victim, aggressor, delta delay, noise ratio and both applied limits |
| Omitted parasitics | Whether to analyze without them | A warning that post-layout effects were not analyzed |
| External oracle | Executable, version, inputs and resource limits | Slack or a typed failure, with the retained process streams |

### Failure facts

No result, report or diagnostic contains a repair candidate or names another tool,
analysis model, inspection step or retry. The approximation that an analysis used
is stated as a fact.

`suggestedActions` is limited to correcting input that violates its contract:
unreadable or missing artifacts, an identity mismatch, a syntax or encoding error at
a reported line or byte, a missing input digest, inconsistent design provenance, an unusable
executable path, or the name of the option that set a refused limit. It never
selects a value. It is empty for timing and crosstalk violations, unsupported
semantics, numerical failures, and external process failures
other than a refused caller limit.

### Commands

`timingengine capabilities` lists only features that the engines execute. The
package publishes no operation catalog or approval command.

### Encoded formats

`STAExecutionResult` and `SignalIntegrityExecutionResult` use schema 5.0.0 and
reject other versions. Their request schemas stay at 4.0.0. Schema 5 removed
`payload.repairCandidates` and `suggestedActions` from violation records.

### Acceptance

| Contract | Verification |
|---|---|
| Setup and hold violations return facts and no action, and encoded results contain no removed key | `ToolAgentBoundaryTests.timingViolationReportsFactsOnly` |
| Crosstalk violations return measured values and applied limits only | `ToolAgentBoundaryTests.crosstalkViolationReportsFactsOnly` |
| Analysis without parasitics states the omission only | `ExecutionContractTests.staEngineEmitsEvidence` |
| Input-contract errors name their correction | `ToolAgentBoundaryTests.inputErrorsNameTheirCorrection`, `TimingCLIProcessTests.openSTAAdapterRejectsNonExecutableFile` |
| A refused caller limit names its option and value | `TimingCLIProcessTests.openSTAVersionProbeFailureRetainsRawBytes` |
| External process failures return no action | `TimingCLIProcessTests.openSTAAdapterRejectsVersionMismatch` |
| Results from earlier schemas are rejected | `ToolAgentBoundaryTests.earlierResultSchemaIsRejected`, `SignalIntegritySemanticTests.completedReaderRejectsMissingOrContradictoryObservations` |
| Capabilities advertise no repair output | `ToolAgentBoundaryTests.capabilitiesListComputedFeaturesOnly` |

## Signal integrity result admission

Use the existing [signal integrity contract](Sources/SignalIntegrityEngine/DESIGN.md)
and [versioned interfaces](INTERFACES.md). The public STA and TimingCore
implementations, package selectors and tracked lock remain unchanged.

| Boundary | Acceptance |
|---|---|
| Input to native SI | Resolve top, constraint targets, parasitic owners, mode, manifest identity and version. Reject drift and unsupported seeds. |
| Native execution | Retain actual deterministic settings, process observations, losses and policy identity. Preserve cancellation and reject invalid settings before publication. |
| Construction and decoding | Schema 5 completion requires matching observed modes, reduction policy, process/version and violation count. Reject missing observations and stale schemas, including after producer substitution. |
| CLI to retained evidence | Compare native numerical results and saved artifacts. Require typed failure or nonzero process exit on invalid inputs. |
| Consumer | Malformed completed SI fails before scope assessment. Native lumped results cannot confer distributed release authority. |

This changes immutable execution data and a validation predicate. Existing
cancellation and persistence transitions are preserved. A single execution
owns its working data. No shared mutable state or new concurrent protocol
is introduced. Test the completed predicate independently of file integrity
and process qualification, then exercise the public constructor, decoder,
native API and CLI and downstream review.
