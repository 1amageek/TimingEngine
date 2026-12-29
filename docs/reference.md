# TimingEngine

TimingEngine is a standalone Swift package for canonical timing data, MMMC static timing analysis, signal-integrity analysis and reproducible timing evidence.

## Responsibility

```mermaid
flowchart LR
    Inputs["Liberty / SDC / SPEF / SDF / design IR"] --> Engine["TimingEngine"]
    Engine --> Results["STA / SI results"]
    Engine --> Evidence["Corpus / correlation / diagnostics"]
    Evidence --> TQ["ToolQualification"]
    TQ --> DFK["DesignFlowKernel policy + approval"]
```

TimingEngine executes analyses and reconstructs retained observations. It does not declare itself production-qualified. ToolQualification validates process evidence, while DesignFlowKernel owns promotion policy and approval.

## Products

| Product | Responsibility |
|---|---|
| `TimingCore` | Liberty, SDC, SDF, SPEF, provenance and canonical timing references |
| `STAEngine` | MMMC setup and hold analysis |
| `SignalIntegrityEngine` | Coupling-aware crosstalk analysis |
| `TimingEngine` | Native engine composition, corpus replay, raw correlation and evidence assessment |
| `timingengine` | Deterministic JSON CLI |
| `opensta-oracle-adapter` | Bounded OpenSTA process integration that verifies and fingerprints the resolved executable before emitting `STAExecutionResult` |

## CircuiteFoundation conformance

STA and signal-integrity engines conform directly to CircuiteFoundation's `Engine` protocol. Requests contain immutable `ArtifactReference` values. Domain results conform independently to `ArtifactProducing`, `DiagnosticReporting` and `EvidenceProviding`.

```mermaid
flowchart LR
    Artifacts["ArtifactReference[]"] --> Request["STARequest"]
    Request --> Engine["STAExecuting"]
    Engine --> Result["STAExecutionResult"]
    Result --> Provenance["EvidenceManifest + diagnostics + artifacts"]
```

There is no universal result envelope or runtime adapter layer.

Native engines are initialized directly. `NativeSTAEngine.capability` and
`NativeSignalIntegrityEngine.capability` expose their versioned capability
records; `TimingEngineService.nativeCapabilities` aggregates those records for
the CLI without acting as an engine factory.

## Evidence model

TimingEngine keeps three concepts separate:

| Concept | Meaning |
|---|---|
| Corpus report | Retained expected observations were replayed |
| External correlation | Raw native and independent-oracle outputs agree for a declared scope |
| Evidence assessment | Available timing observations contain no reported gap |

`TimingEvidenceAssessment.outcome` is computed from findings and is never a production qualification. A correlation report is accepted only after reopening its raw artifacts, verifying SHA-256 and byte count, checking producer and executable identity, confirming common inputs, and recomputing metrics.

All retained correlation artifacts bind location-independent content identity to a workspace-root `ArtifactAvailability`. `--workspace-root` defines the only permitted root capability; symlink traversal, content drift, access-budget exhaustion, and close failure are rejected.

## Supported artifacts

| Domain | Format |
|---|---|
| Timing library | Liberty (`.lib`) |
| Constraints | SDC (`.sdc`) |
| Parasitics | SPEF (`.spef`) |
| Delay annotation | SDF (`.sdf`) |
| Design graph | Canonical JSON IR or supported structural Verilog |
| Results and evidence | Versioned JSON with SHA-256 provenance |

`SDCParser` expands every target in a `get_ports` collection and retains binary
`set_case_analysis` constraints in the mode-specific `TimingConstraintSet`.
Duplicate assignments are normalized, while conflicting assignments in one
mode fail parsing. Input/output delays are emitted once per selected port and a
`get_clocks` option is never misclassified as a port target. Native STA
currently blocks when case analysis reaches analysis because conditional
Liberty-arc pruning is not yet implemented; it does not silently ignore the
mode constraint. Consumers such as DFTEngine own the decision about which
independently parsed modes are required for their operation.

## Build

```bash
swift build
swift run timingengine capabilities
```

## CLI

Inspect or replay standard inputs:

```bash
swift run timingengine parse-liberty --file <library.lib>
swift run timingengine run-corpus \
  --manifest <corpus-manifest.json> \
  --root <corpus-root> \
  --out <workspace-root>/corpus-report.json
```

Run native STA with workspace-relative provenance:

```bash
swift run timingengine run-sta \
  --workspace-root <workspace-root> \
  --design <workspace-root>/design.v \
  --library <workspace-root>/library.lib \
  --constraints <workspace-root>/constraints.sdc \
  --pdk-manifest <workspace-root>/pdk.json \
  --top <top-module>
```

Retain and assess independent-oracle evidence:

```bash
swift run timingengine correlate-oracle \
  --workspace-root <workspace-root> \
  --native-report <workspace-root>/native.json \
  --oracle-report <workspace-root>/oracle.json \
  --corpus-report <workspace-root>/corpus.json \
  --pdk-manifest <workspace-root>/pdk.json \
  --process <process-id> \
  --pdk-version <version> \
  --oracle-id <tool-id> \
  --oracle-version <tool-version> \
  --oracle-path <workspace-root>/tools/oracle

swift run timingengine assess-evidence \
  --workspace-root <workspace-root> \
  --corpus-report <workspace-root>/corpus.json \
  --pdk-manifest <workspace-root>/pdk.json \
  --correlation-report <workspace-root>/correlation.json \
  --oracle-id <tool-id> \
  --oracle-version <tool-version> \
  --oracle-path <workspace-root>/tools/oracle
```

The oracle executable must be retained inside the declared workspace for
correlation. When an adapter snapshots the executable before execution,
`--oracle-path` must identify that immutable executed snapshot recorded by
`ExecutionProvenance.invocation.executable`, not the mutable source path from
which it was copied. Availability alone is not evidence.

The OpenSTA adapter resolves symlinks, requires a regular executable file, queries `-version`, and compares the reported version with `--oracle-version`. It hashes the resolved executable with SHA-256, then prepares the executable and every declared input in a private sibling directory. Only after every snapshot passes integrity verification is that directory atomically committed as the create-only directory `<workspace-root>/.timingengine/runs/<run-id>/opensta/`. Failed preparation removes the private directory and does not consume the run ID, so the same request can be retried after its input problem is corrected. OpenSTA receives only committed snapshot paths. Generated Tcl, stdout, stderr, and input references are retained in the same run directory; executable and input bytes are verified again after analysis. The measured executable digest is recorded in `ExecutionProvenance.supportingTools[].build`. An invalid run ID, reused committed workspace, version mismatch, unreadable binary, or snapshot mutation produces a failed `STAExecutionResult` with a structured diagnostic and a nonzero process exit.

The adapter is a separate executable and requires an explicit workspace root:

```bash
swift run opensta-oracle-adapter \
  --run-id <stable-run-id> \
  --workspace-root <workspace-root> \
  --sta <workspace-root>/tools/opensta \
  --oracle-version <version> \
  --design <workspace-root>/design.v \
  --library <workspace-root>/library.lib \
  --constraints <workspace-root>/constraints.sdc \
  --pdk-manifest <workspace-root>/pdk.json \
  --top <top-module>
```

## Sky130A retained profile

The repository contains a Sky130A `sky130_fd_sc_hd` SS/TT/FF input profile with an SDC and retained SPEF fixture. Qualification outputs are retained as CI artifacts rather than committed generated files. The three exact PDK Liberty assets and an independent OpenSTA executable are external prerequisites and are copied into an evidence workspace before execution. Their declared SHA-256 digests and byte counts are verified; a missing or different asset is a blocked input, never a passing profile.

```bash
OPENSTA_BIN=<opensta-executable> \
OPENSTA_VERSION=<exact-version-token-from-opensta--version> \
SKY130_ROOT=<sky130A-root> \
./Scripts/qualify-sky130A.sh
```

The script builds the Swift products once, then reuses the same executable bytes for the corpus and every corner. It writes raw native output, raw oracle output, correlation, corpus and evidence-assessment artifacts for each PVT corner. ToolQualification must independently reconstruct trust from those retained bytes. These artifacts demonstrate the selected cell family and profile only; they do not establish foundry signoff equivalence.

The mandatory qualification workflow passed for SS, TT and FF with pinned
OpenSTA 3.1.0 and the declared Sky130A assets in GitHub Actions run
`30180622789`. The workflow artifact is the retained evidence handoff; the run
identifier is evidence provenance, not a production qualification claim.

## Test

```bash
xcodebuild test \
  -scheme TimingEngine-Package \
  -destination 'platform=macOS' \
  -parallel-testing-enabled NO
```

Use an external 30-second timeout and run focused suites when diagnosing failures.

## Integration

TimingEngine is independently usable through its typed API and CLI. A runtime such as Xcircuite may resolve project inputs, invoke the same engine protocols and persist results. ToolQualification performs process-evidence validation, and DesignFlowKernel owns policy, approval and resume.

## Current limitations

- The native backend implements a deterministic standards-constrained subset.
- Advanced statistical variation and waveform-resolved crosstalk are not implemented.
- The Sky130A retained profile covers one standard-cell family at three PVT corners; broader cell families and foundry signoff acceptance remain external qualification work.
- Foundry signoff equivalence is not claimed.

See `DESIGN.md`, `INTERFACES.md`, `CAPABILITY.md`, `MILESTONES.md` and `GOAL_STATUS.md` for the complete contracts and status.


## Historical STA consumer dependency alignment

The [historical dependency contract](../DESIGN.md#historical-source-containment-dependency-alignment)
selects PDKKit `2c35305fd943174b98009368cf0481f3b308718f` and transitive CoreSpice `70ebb46d96edf58a173fccc3f76ccb163076238f`.
This pin-only successor of public `d6d0bec0ee5b97a25687ad0db02e127b6d3a9df0` preserves
every implementation, test and resource byte. Earlier runtime receipts retain
their original graph; final Physical integration owns new consumer execution.


## Historical simulation-parameter dependency floor

The [historical dependency contract](../DESIGN.md#historical-simulation-parameter-dependency-alignment)
selects PDKKit `1bd686f8a4b47a90ef136b5f7dbcca7390971b8e`.
Its CoreSpice source is `82eb35e8bc57402880db3529c8a1dc2045349d87`; CF `5f132c58` and SDK `1.2.0` remain fixed.
Source behavior is retained; final Physical integration owns new consumer execution.


## Prior controlled Native public dependency floor

The [selected public dependency contract](../DESIGN.md#stable-public-floor-and-controlled-native-integration)
uses CF and ToolQualification `26.1021.1`, LogicDesign `9fbffcb1`, and PDKKit
`82fddd54`. CoreSpice `2b22cd47` and SDK `1.2.2` are transitive dependencies.
Earlier receipts retain their original graph. The selected strict Native host
gates passed on this resolved public graph; their actual product composition and
finite logical-payload scope are recorded in the
[owning qualification contract](../Sources/STAEngine/PreparedExecution/DESIGN.md#strict-native-qualification-scope).
This does not establish a hard RSS bound, WASM behavior, complete history/corner
coverage, physical qualification or the separate genuine whole-flow CLI.

## Current public dependency graph

[Package.resolved](../Package.resolved) records the exact PDK and simulator revisions.
The [adoption contract](../DESIGN.md#public-pdk-dependency-for-transient-sampling)
defines the native compatibility checks and the scope of earlier results.
