# SignalIntegrityEngine

## Purpose and Scope
Own native lumped signal-integrity observations. Parent: [TimingEngine](../../DESIGN.md). No children.

## Responsibilities and Boundaries
Consume explicit TimingCore cap-load reduction and retain numerical observations,
input identities, approximation evidence and diagnostics. No distributed waveform
solver, extraction, process qualification or flow approval is owned.

## Related Designs
| Design | Relationship | Contract Used | Summary | Cautions |
|---|---|---|---|---|
| [TimingCore reduction](../TimingCore/ParasiticReduction/DESIGN.md) | depends on | Normalized inter-net C and evidence | Cap-load approximation | Internal C is retained as lost dynamic semantics |
| [Canonical model](../TimingCore/CanonicalModel/DESIGN.md) | depends on | Validated design/constraint/SPEF join | Exact physical owner names | No cell/library functional proof |
| [PDKCore](../../../PDKKit/Sources/PDKCore/DESIGN.md) | depends on | PDKManifestCodec and validation | Semantic process/version observations | No corner calibration |
| [TimingEngine](../../DESIGN.md) | parent | Typed result/evidence | Host composition | Completion is not qualification |

## Architecture
```text
Exact SPEF -> source inventory -> explicit reduction -> declared victim R/Cg
    -> noise/delta observations + retained reduction evidence/diagnostics
```

## Contracts and Invariants

Exact input bytes are verified by the asynchronous reader before interpretation.
The PDK input is a SHA-256 input-role JSON manifest; decoded semantic process/version
must match the request. The parsed canonical design must match topDesignName. Each
mode's constraints are validated against that design, and every declared SPEF network
and operator owner resolves to its physical net inventory. A design-known external
aggressor root may lack its own D_NET; this existing partial-coverage profile remains
supported. Empty design/network scope, unknown nets, malformed manifests and mismatched
identities fail before report publication. This join does not claim PDK corner/PVT
calibration or distributed RC signoff, which are not inputs to the lumped SI model.

SignalIntegrityEffectiveConfiguration owns resolved unique modes, exact numerical
thresholds, native algorithm and reduction policy identity plus a recomputed digest.
The caller digest is an expectation, not provenance. Seeded execution is unsupported
and explicitly refused. Completed payloads retain actual settings. Request v4 and result v5
reject old bytes so they cannot claim new admission or cancellation semantics.

Cancellation is checked before/after reads, after reduction, per-operator work and
before store admission. CancellationError becomes cancelled with no completed report.
A successfully returned store is the publication boundary; subsequent cancellation
does not relabel that committed artifact as cancelled. Parser/
reducer/identity/config failures are blocked and persistence failure is failed. Every
invocation owns its state; no shared cache or platform-dependent isolation is added.
The declared lumped numerical profile and existing typed integrity/close failures
remain unchanged. Source byte/record boundaries do not establish strict allocation,
RSS, deadline or zero-copy guarantees for the complete transformation.
Only normalized inter-net physical capacitance contributes to lumped noise and
0.69*R*C delta estimates. Same-net C never becomes grounded or inter-net noise.
Victim scopes remain explicit source-declaring networks, and missing victim R fails.
Evidence retains internal loss, mirror IDs and header comparisons. Source identities
are unchanged. Producer algorithm identity is 3.0.0 and request schema v4 with result schema v5
rejects old result bytes; no new production qualification is claimed.

## Runtime Flows

| Boundary | Admission / terminal behavior |
|---|---|
| Read and parse | Exact binding, semantic joins and cancellation checkpoints |
| Reduce and analyze | Existing lumped equations, finite values, configuration expectation |
| Store admission | Cancellation check before publication; success commits the report |
| Result | Completed observations or blocked/failed/cancelled diagnostics |

## State, Ownership, and Lifecycle
Invocation-local immutable inputs and value collections; no shared mutable state.

## Failure, Concurrency, and Constraints
Typed parsing/reduction/coverage/numeric failures become blocked inputs. Every
numeric ratio/delta/aggregate must remain finite. Records and evidence are bounded
by admitted source bytes/records; no distributed RC solver or Cartesian work occurs.

## Verification and Change Impact
TimingParasiticReductionTests owns raw inventory and reducer invariants. Native
consumer tests own actual noise values, approximation diagnostics and payload
round-trip. SignalIntegritySemanticTests and actual TimingCLIProcessTests own joins, config/seed, cancellation, retained request/result and CLI refusal. Source/schema changes require STA/SI and database composition checks.
