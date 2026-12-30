# Comparison of setup analysis

These programs repeat the results in [GOAL_STATUS.md](../../GOAL_STATUS.md). They run in a
work directory with this content, all supplied by the caller:

| Path | Content |
|---|---|
| `designs/<key>/` | `mapped.v` without black-box modules and `mapped.sdc`. In names of macro pins the brackets are escaped in the SDC |
| `lef/`, `lib/` | Abstracts and Liberty files of the two processes, with the digests of the acceptance profile of PhysicalDesignEngine |
| `placed/<key>.def` | A placement of the design |
| `nets/`, `trees/`, `out/` | Empty directories for results |

A key is `sky130hd-` or `ihp-sg13g2-` with the name of the design.

| Step | Command |
|---|---|
| Build | `swift build -c release --package-path Tool` |
| Read a netlist | `python3 netlist.py designs/$k/mapped.v nets/$k` |
| Wires of the placement | `python3 trees.py $k` |
| Own slacks and SPEF | `SetupAnalysisTool nets/$k designs/$k/mapped.sdc <Liberty files> <ohm> <farad> out/$k trees/$k` |
| OpenSTA | `sta.sh $k lumped_cap $k $k.spef`, or `dmp_ceff_elmore` |
| Compare | `python3 compare.py $k 0.0001` |
| Timing groups | `python3 census.py <tool>` |
| Transistors | `PDK_ROOT=<directory> python3 transistors.py buf_1 5e-11`, then `python3 transistor_errors.py` |

Resistance and capacitance for each micrometer were 1.20565 Ω and 0.172375 fF on SKY130, and
2.07259 Ω and 0.173072 fF on IHP SG13G2. Zero resistance gives the comparison of the graph alone.
The transistor cases were `buf_1`, `buf_4`, `nand2_1`, `nor3_1` and `a221oi_1` with input
transitions of 50 and 300 ps.
