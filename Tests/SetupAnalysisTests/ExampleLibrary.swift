import Foundation
import SetupAnalysis
import TimingCore

/// A library whose tables are planes, so that every expected value follows from a sum.
///
/// Units are 1 ns and 1 pF. A cell has the delay `base + slew + 10 * load` and the transition `0.1 + 10 * load`.
enum ExampleLibrary {
    static func transfer(_ base: Double) -> String {
        func plane(_ value: (Double, Double) -> Double) -> String {
            "values(\"\(value(0, 0)), \(value(0, 0.1))\", \"\(value(1, 0)), \(value(1, 0.1))\");"
        }
        let delay = plane { base + $0 + 10 * $1 }, transition = plane { 0.1 + 10 * $1 }
        return "cell_rise(d) { \(delay) } cell_fall(d) { \(delay) } rise_transition(d) { \(transition) } fall_transition(d) { \(transition) }"
    }

    static func constraint(_ value: Double) -> String {
        "rise_constraint(scalar) { values(\"\(value)\"); } fall_constraint(scalar) { values(\"\(value)\"); }"
    }

    static func timing(_ pin: String, _ type: String, _ body: String, _ extra: String = "") -> String {
        "timing() { related_pin : \"\(pin)\"; timing_type : \(type); \(extra) \(body) }"
    }

    static func input(_ name: String, _ timing: String = "") -> String {
        "pin(\(name)) { direction : input; capacitance : 0.001; \(timing) }"
    }

    static let head = """
        time_unit : "1ns"; capacitive_load_unit(1, pf);
        lu_table_template(d) { variable_1 : input_net_transition; variable_2 : total_output_net_capacitance; index_1("0, 1"); index_2("0, 0.1"); }
        """

    static let cells = """
        cell(BUF) { \(input("A")) pin(Y) { direction : output; function : "A"; \(timing("A", "combinational", transfer(1), "timing_sense : positive_unate;")) } }
        cell(INV) { \(input("A")) pin(Y) { direction : output; function : "!A"; \(timing("A", "combinational", transfer(1), "timing_sense : negative_unate;")) } }
        cell(AND) { \(input("A")) \(input("B")) pin(Y) { direction : output; function : "A B";
          \(timing("A", "combinational", transfer(1), "timing_sense : positive_unate;")) \(timing("B", "combinational", transfer(1), "timing_sense : positive_unate;")) } }
        cell(XOR) { \(input("A")) \(input("B")) pin(Y) { direction : output; function : "A ^ B";
          \(timing("A", "combinational", transfer(1), "timing_sense : positive_unate; when : \"!B\";"))
          \(timing("A", "combinational", transfer(3), "timing_sense : negative_unate; when : \"B\";"))
          \(timing("B", "combinational", transfer(1), "timing_sense : non_unate;")) } }
        cell(HIGH) { pin(Y) { direction : output; function : "1"; } }
        cell(DFF) { ff(IQ, IQN) { next_state : "D"; clocked_on : "CK"; }
          \(input("CK")) \(input("D", timing("CK", "setup_rising", constraint(0.5)) + timing("CK", "hold_rising", constraint(0.1))))
          \(input("R", timing("CK", "recovery_rising", constraint(0.7))))
          pin(Q) { direction : output; function : "IQ"; \(timing("CK", "rising_edge", transfer(2)))
            \(timing("R", "clear", transfer(1), "timing_sense : positive_unate;")) } }
        cell(LAT) { latch(IQ, IQN) { data_in : "D"; enable : "!GN"; }
          \(input("GN")) \(input("D", timing("GN", "setup_rising", constraint(0.5))))
          pin(Q) { direction : output; function : "IQ"; \(timing("GN", "falling_edge", transfer(2)))
            \(timing("D", "combinational", transfer(1), "timing_sense : positive_unate;")) } }
        """

    static func view(_ used: Set<String>, cells: String = cells, head: String = head) throws -> LibertyTimingView {
        try LibertyParser().timingView(of: Data("library(example) { \(head) \(cells) }".utf8), cells: used)
    }
}
