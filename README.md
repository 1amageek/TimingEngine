# TimingEngine

TimingEngine performs static timing and signal-integrity analysis over exact logic,
constraint, library, and parasitic inputs.

## Responsibility

| TimingEngine owns | TimingEngine does not own |
|---|---|
| Timing graph, clocks, constraints, paths, corners, and diagnostics | Canonical timing database persistence |
| STA and crosstalk/signal-integrity algorithms | Logic synthesis or physical routing |
| Liberty and timing-constraint handling | PDK/library discovery or tool qualification |
| Raw timing evidence and explicit oracle adapter contracts | Workspace orchestration, approval, or release policy |

`TimingDesignDatabaseIntegration` persists timing state and exact source bindings.
Xcircuite dispatches STA through FlowRuntime and retains candidate-bound evidence.

## Public products

| Product | Role |
|---|---|
| `TimingCore` | Timing IR, requests, constraints, and diagnostics |
| `STAEngine` | Static timing analysis |
| `TimingPDKProfileInspection` | Liberty checks for a process profile |
| `SignalIntegrityEngine` | Crosstalk and signal-integrity analysis |
| `TimingEngine` | High-level composition |
| `timingengine` | Headless CLI |
| `opensta-oracle-adapter` | Explicit external oracle adapter |

## Start here

```bash
swift build
swift run timingengine --help
```

## Documentation

- [Detailed timing and CLI reference](docs/reference.md)
- [Design](DESIGN.md)
- [Requirements](REQUIREMENTS.md)
- [Current work](REMAINING_TASKS.md)
