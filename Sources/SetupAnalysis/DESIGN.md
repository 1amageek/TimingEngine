# Setup Analysis

## Purpose and scope

Block-based setup analysis of a gate netlist in memory. Parent:
[TimingEngine](../../DESIGN.md). [SPEC.md](../../SPEC.md#setup-analysis-of-a-design-in-memory)
owns the requirements TE-SA-1 to TE-SA-8. The module depends on `TimingCore` and the
Boolean operations of `LogicIR` only.

Hold, clock trees with delay, coupling, path exceptions and statistical variation are
outside this module. The [path engine](../STAEngine/DESIGN.md) owns its own subset of them.

## Structure

```mermaid
flowchart LR
    Lib["Liberty bytes"] --> View["LibertyTimingView (TimingCore)"]
    SDC["SDC bytes"] --> Constraints["SetupConstraints"]
    Netlist["SetupNetlist"] --> Graph["SetupAnalyzer: resolved, ordered graph"]
    View --> Graph
    Constraints --> Graph
    Wires["WireEstimate"] --> Pass["one forward and one backward pass"]
    Graph --> Pass --> Report["SetupReport"]
```

| Type | Meaning |
|---|---|
| `LibertyTimingView` | Selected cells of one library: pins with capacitance by edge, arcs, setup and recovery checks, thresholds, units, omitted groups by type |
| `SetupConstraints` | Clocks, port delays, loads and transitions in seconds and farads |
| `SetupNetlist` | Ports, instances, nets by terminals |
| `SetupAnalyzer` | Resolved graph in topological order. Every refusal of the input happens in its initializer. Reused for all wires of one netlist |
| `WireEstimate` | Segments between the terminals of each net, one for each analysis |
| `SetupReport` | Slacks |

All of them are values. No state is shared.

## Equations

All quantities are for each signal edge. *Slew* is the transition time as the library states it.

| Step | Rule |
|---|---|
| Load of a driver | Wire capacitance and the capacitances of the sinks for that edge |
| Cell | Delay and transition from the tables at the merged input slew and the load. Beyond a table the outer cell is continued linearly |
| Merge | The largest slew and, for each launching edge, the latest arrival of all arcs that can switch |
| Wire | Each half of the capacitance of a segment lies at an end. The Elmore delay τ to a sink is the time constant of one pole that a ramp of the slew of the driver drives. Delay and slew at the sink are those of its response |
| Libraries with other thresholds | At a sink of another library, delay and slew are converted to the thresholds of that library, as OpenSTA does |
| Clock | Each clock edge that reaches a pin through wires and gates is recorded, with inversion. It arrives at the edge time plus the latency, with the stated transition |
| Check | slack = separation + latency − uncertainty − constraint − arrival. The separation is the smallest positive time from the launching to the capturing edge over the common period |
| Latch | Data before the opening edge has its slack to that edge. Later data borrows: the slack is zero, and the output continues with the borrowed time, up to the closing edge less the setup time |
| Gated clock | If one level of the clock fixes the output of a gate, the other inputs must settle before the clock leaves that level. The constraint is zero |
| Constants | Tie cells and the functions of the cells give constant pins. An arc whose condition is false, whose output is constant, or whose output cannot depend on its input is removed. The sense is that of the function that remains |

## Costs

*A* arcs, *P* pins and *L* launching edges: the initializer is O(*A* + *P*), an analysis
O((*A* + *P*) · *L*) in time and O(*A* + *P* · *L*) in space. Tables lie in one buffer.

## Failure

`SetupAnalysisError` names the object and the reason. No partial report exists.
Cancellation is checked during the passes and thrown as `CancellationError`.

## Verification

`SetupAnalysisTests` owns hand-computed cases and the refusals. `LibertyTimingViewTests`
owns the reconciliation of the timing groups. The comparison with OpenSTA is recorded in
[GOAL_STATUS.md](../../GOAL_STATUS.md).
