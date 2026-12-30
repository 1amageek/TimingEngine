import Foundation
import SetupAnalysis
import Testing

/// Checks what the reader takes from an SDC source and what it refuses.
struct SetupConstraintsTests {
    private func read(_ source: String) throws -> SetupConstraints {
        try SetupConstraints(sdc: Data(source.utf8), timeUnit: 1e-9, capacitanceUnit: 1e-12)
    }

    @Test func readsWrittenConstraints() throws {
        let constraints = try read(#"""
            # A comment with [brackets
            current_design top
            create_clock -name core -period 2.0000 [get_ports {clk}]; create_clock -name v -period 4 \
              -waveform {1.0 3.0}
            set_clock_latency 0.5 [get_clocks {core v}]
            set_clock_uncertainty -hold 9 [get_clocks core]
            set_input_delay 0.3 -clock [get_clocks {v}] -add_delay [get_ports {data[3]}]
            set_input_delay 0.2 -clock [get_clocks {v}] -add_delay [get_ports {data[3]}]
            set_input_delay -min 7 -clock v [get_ports {data[3]}]
            set_assigned_transition -rise 0.1 [get_pins {u/x[1]$_DFF_/HI}]
            """#)
        #expect(constraints.design == "top")
        #expect(constraints.clocks.map(\.name) == ["core", "v"])
        #expect(constraints.clocks.map(\.port) == ["clk", nil])
        #expect(constraints.clocks[1].riseTime == 1 * 1e-9 && constraints.clocks[1].fallTime == 3 * 1e-9)
        #expect(constraints.clocks.allSatisfy { $0.latency == 0.5e-9 && $0.uncertainty == 0 })
        #expect(constraints.inputDelays == [.init(port: "data[3]", clock: "v", delay: .init(rise: 0.3e-9, fall: 0.3e-9))])
        #expect(constraints.assignedTransitions["u/x[1]$_DFF_/HI"]?.rise == 0.1 * 1e-9)
        #expect(constraints.assignedTransitions["u/x[1]$_DFF_/HI"]?.fall == nil)
    }

    @Test(arguments: [
        "set_false_path -from [get_ports a]", "set_propagated_clock [get_clocks c]", "set_clock_latency -source 1 [get_clocks c]",
        "create_clock -name d -period 1 -add [get_ports a]", "set_input_delay 1 [get_ports a]", "set_load 1 [all_outputs]",
        "set_input_delay 1 -clock c -source_latency_included [get_ports a]",
    ]) func refusesWhatItDoesNotEvaluate(command: String) throws {
        do {
            _ = try read("create_clock -name c -period 1\n" + command)
            Issue.record("Accepted \(command)")
        } catch SetupAnalysisError.unsupportedConstraint(let line, _) { #expect(line == 2) }
    }

    @Test(arguments: [
        "create_clock -name d", "create_clock -name d -period 0", "create_clock -name c -period 1", "set_clock_latency 1 [get_clocks x]",
        "set_input_delay x -clock c [get_ports a]", "set_load -1 [get_ports a]", "set_load $x [get_ports a]", "set_load 1 [get_ports {a]",
        "create_clock -name d -period 2 -waveform {1}",
    ]) func refusesInvalidCommands(command: String) throws {
        do {
            _ = try read("create_clock -name c -period 1\n" + command)
            Issue.record("Accepted \(command)")
        } catch SetupAnalysisError.constraint(let line, _) { #expect(line == 2) }
    }
}
