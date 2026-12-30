import Foundation
import Testing
import TimingCore

/// Checks that a timing view represents every timing group or fails.
struct LibertyTimingViewTests {
    private func cell(_ body: String, head: String = "") throws -> LibertyTimingView.Cell {
        let view = try ExampleLibrary.view(["X"], cells: "cell(X) { \(body) }", head: ExampleLibrary.head + head)
        return try #require(view.cells["X"])
    }

    @Test func groupsAreArcsChecksOrCounted() throws {
        let view = try ExampleLibrary.view(["DFF", "LAT", "XOR"])
        let register = try #require(view.cells["DFF"])
        #expect(register.arcs.map(\.launch) == [.edge(.rise)])
        #expect(register.checks.map(\.kind) == [.setup, .recovery])
        #expect(register.omitted == ["hold_rising": 1, "clear": 1])
        #expect(view.cells["LAT"]?.isLatch == true)
        #expect(view.cells["XOR"]?.arcs.count == 3)
        #expect(view.cells["XOR"]?.arcs.filter { $0.condition != nil }.count == 2)
        #expect(view.cells["INV"] == nil)
    }

    @Test func busesBecomeBitsWithTheirOwnAttributes() throws {
        let cell = try cell("""
            \(ExampleLibrary.input("CK"))
            bus(D) { bus_type : pair; direction : input; capacitance : 0.002;
              pin(D[1]) { capacitance : 0.003; }
              pin(D[1:0]) { \(ExampleLibrary.timing("CK", "setup_rising", ExampleLibrary.constraint(0.5))) \(ExampleLibrary.timing("CK", "hold_rising", ExampleLibrary.constraint(0))) } }
            bus(Q) { bus_type : pair; direction : output;
              pin("Q[1:0]") { \(ExampleLibrary.timing("CK", "falling_edge", ExampleLibrary.transfer(1))) } }
            """, head: "type(pair) { base_type : array; bit_from : 1; bit_to : 0; }")
        #expect(cell.pins.map(\.name) == ["CK", "D[1]", "D[0]", "Q[1]", "Q[0]"])
        #expect(cell.pins.map { ($0.riseCapacitance * 1e15).rounded() } == [1, 3, 2, 0, 0])
        #expect(cell.checks.map(\.constrained) == [1, 2])
        #expect(cell.omitted == ["hold_rising": 1])
        #expect(cell.arcs.map(\.to) == [3, 4])
        #expect(cell.arcs.allSatisfy { $0.launch == .edge(.fall) })
    }

    @Test func capacitancesOfEachEdge() throws {
        let cell = try cell("""
            pin(A) { direction : input; capacitance : 0.001; rise_capacitance : 0.002; fall_capacitance_range(0.001, 0.004); }
            """)
        #expect((cell.pins[0].riseCapacitance * 1e15).rounded() == 2)
        #expect((cell.pins[0].fallCapacitance * 1e15).rounded() == 4)
    }

    @Test func valueEndsBeforeTheNextStatement() throws {
        let cell = try cell("""
            \(ExampleLibrary.input("A"))
            pin(Y) { direction : output; timing() {
              related_pin : "A"
              when : "(A
                & A)"
              sdf_cond : "A"
              timing_type : rising_edge
              \(ExampleLibrary.transfer(1)) } }
            """)
        #expect(cell.arcs.map(\.launch) == [.edge(.rise)])
        #expect(cell.arcs[0].condition?.symbols == ["A"])
    }

    @Test(arguments: [
        ("nochange_high_high", ExampleLibrary.transfer(1)), ("three_state_enable", ExampleLibrary.transfer(1)), ("non_seq_setup_rising", ExampleLibrary.constraint(1)),
        ("combinational", "cell_rise(d) { values(\"1, 1\", \"1, 1\"); }"), ("combinational", ""), ("setup_rising", ""),
        ("combinational", "mode(a, b); " + ExampleLibrary.transfer(1)), ("combinational", "cell_rise(none) { values(\"1\"); } rise_transition(scalar) { values(\"1\"); }"),
    ]) func refusesWhatItCannotRepresent(type: String, body: String) {
        #expect(throws: TimingError.self) {
            try cell("\(ExampleLibrary.input("A")) pin(Y) { direction : output; \(ExampleLibrary.timing("A", type, body)) }")
        }
    }

    @Test func refusesMissingFacts() {
        #expect(throws: TimingError.self) { try cell("pin(A) { capacitance : 1; }") }
        #expect(throws: TimingError.self) { try cell("pin(A) { direction : input; }") }
        #expect(throws: TimingError.self) { try cell("bus(A) { bus_type : none; direction : input; capacitance : 1; }") }
        #expect(throws: TimingError.self) {
            try cell("pin(Y) { direction : output; \(ExampleLibrary.timing("B", "combinational", ExampleLibrary.transfer(1))) }")
        }
    }
}
