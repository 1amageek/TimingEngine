# TimingEngine Interface Contract

## Engine protocols

```swift
public protocol STAExecuting: Engine
where Request == STARequest, Output == STAExecutionResult {}
```

Signal-integrity execution follows the same direct-conformance pattern. Requests are `Sendable`, schema-versioned values containing `TimingArtifactBinding` inputs: a location-independent `ArtifactReference` plus one execution-scoped `ArtifactAvailability`. Results retain the same exact input bindings, expose domain payloads, and conform independently to `ArtifactProducing`, `DiagnosticReporting` and `EvidenceProviding`.

There is no compatibility envelope or runtime adapter layer. Native implementations conform to the public engine protocols directly.

Native preparation and exact execution interfaces are owned by
[PreparedExecution](Sources/STAEngine/PreparedExecution/DESIGN.md).
Their source/configuration/characterization contracts and schema v4 migration are
implemented. STAExecuting remains the direct engine interface.

Callers initialize `NativeSTAEngine` or `NativeSignalIntegrityEngine` directly,
or inject protocol-conforming implementations into `TimingEngineService`.
Each native engine owns its `TimingCapability` declaration. Capability records
use `schemaVersion`; decoding rejects records from an unsupported schema.

## Evidence interfaces

Native STA requires explicit `requestedCornerIDs` and explicit supported corner
IDs on every `TimingLibraryReference`. The retained PDK manifest must validate
and match `processID` / `pdkVersion`. Each selected corner's Liberty view and
cross-view mapping must bind the supplied library's exact SHA-256 and byte count.
Each corner receives its own parsed library. `STAPayload.processSelection` retains
the admitted process/version, manifest identity, PVT corner definitions and exact
library identities; blocked results omit this selection and publish no report.
The detailed authority is [ProcessCorners](Sources/STAEngine/ProcessCorners/DESIGN.md).

`timingengine run-sta` requires `--corner`, `--process` and `--pdk-version` together
with design, library, constraints and PDK manifest paths. A missing option or
unknown/mismatched selection exits nonzero. Developers can verify the native
process/corner path using:

```bash
python3 -c 'import subprocess; subprocess.run(["swift", "test", "--build-path", ".build", "--filter", "STAProcessCornerTests|TimingCLIProcessTests"], timeout=300, check=True)'
```

| Interface | Role |
|---|---|
| `TimingCorpusRunning` | Replay retained timing observations |
| `TimingExternalCorrelationVerifying` | Reopen raw artifacts and reconstruct correlation |
| `TimingEvidenceEvaluating` | Produce a non-authoritative evidence assessment |
| `TimingPDKEvidenceBuilding` | Observe PDK manifest/assets under a declared workspace root |

`TimingEvidenceAssessment` is an observation report. Its derived outcome is not a production qualification or flow approval.

## Artifact access

`TimingArtifactReading` is asynchronous because artifact access may involve I/O. The filesystem implementation opens the declared availability through `ArtifactRootCapability`, consumes bounded pages, verifies the terminal receipt, and propagates session/root close failures. The in-memory implementation verifies byte count and SHA-256 for the same content identity. Synchronous trust paths are not part of the contract.

External correlation requires one explicit workspace root. Every retained artifact uses a workspace-root `ArtifactAvailability` and is resolved only through that root capability. ToolQualification consumes retained raw evidence through the host integration boundary; TimingCore does not depend on ToolQualification.

## OpenSTA process boundary

`opensta-oracle-adapter` requires `--workspace-root` and a stable
`--run-id`. It creates exactly one immutable execution directory at
`.timingengine/runs/<run-id>/opensta/`, snapshots the measured executable and
all declared design, Liberty, SDC, PDK, and optional SPEF inputs, and executes
only those snapshots. Generated Tcl, stdout, stderr, and snapshot references
remain in that run directory. Reusing an existing run directory, path-unsafe
run IDs, input mutation, and executable mutation fail closed.

## Error contract

- Throw when no valid typed result or assessment can be produced.
- Emit typed diagnostics for design findings. [SPEC.md](SPEC.md#tool-and-agent-responsibility)
  limits their suggested actions to input corrections.
- Represent missing prerequisites or unsupported semantics as blocked.
- Preserve cancellation as cancelled.
- Do not swallow parsing, process, integrity or persistence errors.

## Runtime integration

An integrating runtime resolves project references, verifies digests, invokes
the injected engine, persists returned artifacts and maps diagnostics to flow
stage results. ToolQualification evaluates process evidence. DesignFlowKernel
owns approval and resume transitions.

`TimingEngineService.nativeCapabilities` aggregates native capability records
for the CLI without acting as an engine factory.

## Prepared native STA

`NativeSTAEngine` conforms directly to `STAExecutionPreparing` and
`STAPreparedExecuting`. Call `prepare(request, resources:)`, compare the actual
prepared observations, then `execute(prepared)`. `STAExecutionResources` supplies
one verified reader, optional `TimingInspectedLibertySources`, owned grammar limits
and accounting, and independent native transform/scenario ceilings. Prepared owner
construction is internal and non-Codable. Execution never reopens artifact paths.

`STARequest` uses schema v4; `STAExecutionResult` and its payload use schema v5. The request
configuration digest is only an expectation; effective provenance is produced from
resolved settings. `STACharacterizationPolicy.declaredCornerSelection` retains raw
source facts and exact declared selection. `requireObservedConditions` requires
one explicit `STACharacterizationBinding` per corner and exact voltage/temperature
match. Numeric process remains unmapped. Supplied randomSeed is unsupported.

The CLI accepts `--condition`, `--max-paths` and
`--expected-configuration-digest`; condition selects the observed policy. Native
actual config/characterization records are present in emitted v5 results. Old
schemas are rejected by the canonical reader, including external correlation.

## Bounded External Oracle Dependency Migration

TimingExternalOracleRequest schema 3 requires maximumOutputByteCount and
cleanupTimeoutSeconds from its caller. OpenSTA CLI requires
--maximum-output-bytes and --cleanup-timeout, including version probing.
Typed lower process failures preserve exact raw Data, the original cause and any
pending cleanup handle; callers must close or transfer that handle. Existing
STA schema 4 and initial-context record version 1 retain their own authority.
See [OpenSTA](Sources/OpenSTAOracleAdapter/DESIGN.md) and
[external oracle consumption](Sources/TimingEngine/DESIGN.md).

## Strict Prepared Request CLI

The source-owned schema-4 request may be executed through `run-sta --request`
with an explicit bounded request-file size and workspace root. Strict source
validation against the same Prepared owner precedes artifact publication.
All request/source/native resource overrides and refusal rules are owned by
[TimingCLI](Sources/TimingCLI/DESIGN.md); the CLI cannot invent source conditions.

## Native signal-integrity admission

Native SI 3.0.0 request schema v4 and result schema v5 admit exact design/top, constraint targets,
SPEF owner nets and validated manifest process/version. Completed payloads retain
actual deterministic configuration and process observations; old schemas, missing
settings and contradictory configuration are rejected by readers. Explicit seeds
are unsupported. Cancellation preserves cancelled status and publishes no report
before the artifact-store admission checkpoint. A successful store is the publication
boundary. See [SI design](Sources/SignalIntegrityEngine/DESIGN.md).

`timingengine run-si --workspace-root ROOT --design FILE --constraints FILE
--pdk-manifest FILE --spef FILE --top NAME --process ID --pdk-version VERSION`
executes the native lumped profile directly. Optional `--mode`, `--max-delta-delay`,
`--max-noise-ratio`, `--expected-configuration-digest`, `--design-digest`, `--run-id`
and `--out` retain caller selections; `--out` requires a workspace root. Execution
completion is distinct from the violation count. Thresholds default to the existing
finite unbounded-selection value; CLI refuses nonfinite/negative values. SI does not
claim library-cell, corner calibration or process-qualified waveform signoff.

## Setup analysis in memory

`SetupAnalysis` has no files and no engine protocol. A caller builds one analyzer for
each corner and uses it for any number of wire estimates:

```swift
let view = try LibertyParser().timingView(of: libertyData, cells: usedCells)
let constraints = try SetupConstraints(sdc: sdcData, timeUnit: view.timeUnit, capacitanceUnit: view.capacitanceUnit)
let analyzer = try SetupAnalyzer(netlist: netlist, views: [view], constraints: constraints)
let report = try analyzer.report(for: wires)
```

`SetupConstraints(sdc:)` reads `current_design`, `create_clock`, `set_clock_latency`,
`set_clock_uncertainty`, `set_clock_transition`, `set_input_delay`, `set_output_delay`,
`set_input_transition`, `set_assigned_transition` and `set_load`. Values that state only the
earliest case (`-min`, `-hold`) have no part in setup analysis. Any other command or
option fails with its line. [The design](Sources/SetupAnalysis/DESIGN.md) owns the meaning.
