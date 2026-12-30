import Foundation
import SetupAnalysis
import Testing
import TimingCore

/// Compares computed slacks with sums of the planes of ``ExampleLibrary``.
struct SetupAnalyzerTests {
    /// Builds a netlist from lines such as `n1 = u1.Y u2.A` with ports named alone.
    private func netlist(inputs: [String], outputs: [String], _ instances: [(String, String)], _ nets: String) -> SetupNetlist {
        let ports = inputs.map { SetupNetlist.Port(name: $0, direction: .input) } + outputs.map { .init(name: $0, direction: .output) }
        let nets = nets.split(separator: "\n").map { line -> SetupNetlist.Net in
            let words = line.split(separator: " ").map(String.init)
            return .init(name: words[0], terminals: words.dropFirst(2).map { word in
                let parts = word.split(separator: ".").map(String.init)
                guard parts.count == 2 else { return .port(ports.firstIndex { $0.name == word } ?? -1) }
                return .pin(instance: instances.firstIndex { $0.0 == parts[0] } ?? -1, name: parts[1])
            })
        }
        return .init(name: "top", ports: ports, instances: instances.map { .init(name: $0.0, cell: $0.1) }, nets: nets)
    }

    private func analyzer(_ netlist: SetupNetlist, _ sdc: String) throws -> SetupAnalyzer {
        let view = try ExampleLibrary.view(Set(netlist.instances.map(\.cell)))
        return try SetupAnalyzer(netlist: netlist, views: [view],
                                 constraints: .init(sdc: Data(sdc.utf8), timeUnit: view.timeUnit, capacitanceUnit: view.capacitanceUnit))
    }

    /// Joins the terminals of each net to its first one.
    private func wires(_ netlist: SetupNetlist, resistance: Double = 0, capacitance: Double = 0) -> WireEstimate {
        var wires = WireEstimate()
        for net in netlist.nets {
            wires.appendNet(net.terminals.indices.dropFirst().map { .init(from: 0, to: $0, resistance: resistance, capacitance: capacitance) })
        }
        return wires
    }

    private func slacks(_ report: SetupReport) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: report.endpoints.map { ($0.name, ($0.slack * 1e15).rounded() / 1e6) })
    }

    private static let clock = "create_clock -name ck -period 10 [get_ports ck]\n"

    /// Two registers with an inverter between them.
    private var pipeline: SetupNetlist {
        netlist(inputs: ["ck", "in"], outputs: ["out"], [("a", "DFF"), ("i", "INV"), ("b", "DFF")], """
            ck = ck a.CK b.CK
            in = in a.D
            q = a.Q i.A
            d = i.Y b.D
            out = b.Q out
            """)
    }

    @Test func registersPortsLoadsAndLatency() throws {
        let analyzer = try analyzer(pipeline, Self.clock + """
            set_clock_latency 0.25 [get_clocks ck]
            set_clock_uncertainty 0.05 [get_clocks ck]
            set_input_delay 1 -clock ck [get_ports in]
            set_output_delay 2 -clock [get_clocks ck] [get_ports {out}]
            set_load 0.02 [get_ports out]
            """)
        let report = try analyzer.report(for: wires(pipeline))
        // a: 2 + 0.01 at transition 0.11. i: 1 + 0.11 + 0.01.
        // out: 10 - 0.05 - 2 - (2 + 0.2).
        #expect(slacks(report) == ["a/D": 8.45, "b/D": 6.32, "out": 5.75])
        #expect(report.unconstrainedEndpoints == ["a/R", "b/R"])
        #expect(report.totalNegativeSlack == 0)
        let nets = report.netSlacks.map { $0.map { ($0 * 1e15).rounded() / 1e6 } }
        #expect(nets == [nil, 8.45, 6.32, 6.32, 5.75])
    }

    @Test func wiresAddLoadDelayAndTransition() throws {
        let analyzer = try analyzer(pipeline, Self.clock)
        // 1 kohm and 2 fF for each wire: tau = 1000 * (1 + 1) fF = 2 ps, small against a transition of 0.13 ns.
        let slack = try #require(slacks(try analyzer.report(for: wires(pipeline, resistance: 1_000, capacitance: 2e-15)))["b/D"])
        // For a slow ramp the wire delays by tau, keeps the transition and hides almost nothing of its capacitance.
        #expect(abs(slack - (10 - 0.5 - (2 + 0.03 + 0.002) - (1 + 0.13 + 0.03 + 0.002))) < 1e-3)
        // For a fast one it is slower than tau * ln 2 and widens the transition.
        let slow = try #require(slacks(try analyzer.report(for: wires(pipeline, resistance: 1_000_000, capacitance: 2e-15)))["b/D"])
        #expect(slow < slack - 2 * 2 * log(2))
    }

    @Test func constantPinsRemoveArcs() throws {
        func slack(_ constant: Bool) throws -> Double? {
            let design = netlist(inputs: ["ck", "x"], outputs: [], [("a", "DFF"), ("g", "XOR"), ("b", "DFF"), ("h", "HIGH")], """
                ck = ck a.CK b.CK
                x = x
                q = a.Q g.A
                c = \(constant ? "h.Y" : "x") g.B
                d = g.Y b.D
                """.replacingOccurrences(of: constant ? "" : "x = x\n", with: ""))
            return slacks(try analyzer(design, Self.clock).report(for: wires(design)))["b/D"]
        }
        // With B at one only the arc with the base 3 remains. Both arcs give the same worst case otherwise.
        #expect(try slack(true) == 10 - 0.5 - 2.01 - 3.12)
        #expect(try slack(false) == 10 - 0.5 - 2.01 - 3.12)
        let blocked = netlist(inputs: ["ck"], outputs: [], [("a", "DFF"), ("n", "INV"), ("g", "AND"), ("b", "DFF"), ("h", "HIGH")], """
            ck = ck a.CK b.CK
            q = a.Q g.A
            c = h.Y n.A
            z = n.Y g.B
            d = g.Y b.D
            """)
        let report = try analyzer(blocked, Self.clock).report(for: wires(blocked))
        #expect(report.endpoints.isEmpty)
        #expect(report.unconstrainedEndpoints == ["a/D", "a/R", "b/R"])
    }

    @Test func latchBorrowsAndGateIsChecked() throws {
        let design = netlist(inputs: ["ck", "en"], outputs: ["out"], [("l", "LAT"), ("g", "AND"), ("b", "DFF")], """
            ck = ck l.GN g.B
            en = en l.D
            e = l.Q g.A
            gck = g.Y b.CK
            out = b.Q out
            """)
        func report(_ delay: Double) throws -> [String: Double] {
            slacks(try analyzer(design, Self.clock + """
                set_input_delay \(delay) -clock ck [get_ports en]
                set_output_delay 1 -clock ck [get_ports out]
                """).report(for: wires(design)))
        }
        // The latch is open from 5 to 10. The enable must settle before the clock rises at 10.
        // Without borrowing the enable starts at 5 with 2.01 for the latch. The gated clock is ideal.
        #expect(try report(1) == ["l/D": 4, "g/A": 5 - 2.01, "out": 10 - 1 - 2])
        // Data at 8 passes the latch with 1.01.
        #expect(try report(8) == ["l/D": 0, "g/A": 10 - 8 - 1.01, "out": 7])
        // Beyond the closing edge less the setup time the latch fails.
        #expect(try report(9.75)["l/D"] == -0.25)
    }

    @Test func edgesOfTwoClocks() throws {
        let analyzer = try analyzer(pipeline, """
            create_clock -name ck -period 10 [get_ports ck]
            create_clock -name fast -period 4 -waveform {1 3}
            set_input_delay 0 -clock fast [get_ports in]
            set_input_delay 0.5 -clock fast -clock_fall -add_delay [get_ports in]
            """)
        let report = try analyzer.report(for: wires(pipeline))
        // Edges at 1 and 3 in steps of the common divisor 2 come as close as 1 to those of ck.
        #expect(slacks(report)["a/D"] == 1 - 0.5 - 0.5)
        #expect(report.endpoints.first?.launchClock == "fast")
    }

    @Test func otherThresholdsConvertTheTransition() throws {
        // The second library measures between 30 and 70 percent and states twice the measured time.
        let near = try ExampleLibrary.view(["DFF"])
        let far = try ExampleLibrary.view(["BUF"], head: ExampleLibrary.head + """
            slew_lower_threshold_pct_rise : 30; slew_upper_threshold_pct_rise : 70;
            slew_lower_threshold_pct_fall : 30; slew_upper_threshold_pct_fall : 70; slew_derate_from_library : 0.5;
            """)
        let design = netlist(inputs: ["ck"], outputs: [], [("a", "DFF"), ("i", "BUF"), ("b", "DFF")], """
            ck = ck a.CK b.CK
            q = a.Q i.A
            d = i.Y b.D
            """)
        let constraints = try SetupConstraints(sdc: Data(Self.clock.utf8), timeUnit: 1e-9, capacitanceUnit: 1e-12)
        let slack = slacks(try SetupAnalyzer(netlist: design, views: [near, far], constraints: constraints).report(for: wires(design)))["b/D"]
        // 0.11 from 20 to 80 percent is 0.11 * 0.4 / 0.6 / 0.5 in the terms of the second library.
        let converted = 0.11 * 0.4 / 0.6 / 0.5
        let expected = 10 - 0.5 - 2.01 - 1.01 - converted
        #expect(abs(try #require(slack) - expected) < 2e-6)
    }

    @Test func refusals() throws {
        func error(_ netlist: SetupNetlist, _ sdc: String = Self.clock) -> SetupAnalysisError? {
            do { _ = try analyzer(netlist, sdc); return nil } catch { return error as? SetupAnalysisError }
        }
        func design(_ nets: String, _ cells: [(String, String)] = [("i", "INV"), ("j", "INV")]) -> SetupNetlist {
            netlist(inputs: ["ck"], outputs: [], cells, nets)
        }
        #expect(error(design("a = ck i.A", [("i", "NONE")])) == .undeclaredCell(instance: "i", cell: "NONE"))
        #expect(error(design("a = ck i.Z")) == .unknownTerminal(net: "a", terminal: "i/Z"))
        #expect(error(design("a = i.Y j.Y")) == .severalDrivers(net: "a"))
        #expect(error(design("a = ck i.A\nb = j.Y i.A")) == .repeatedTerminal(net: "b", terminal: "i/A"))
        #expect([.combinationalLoop(pin: "i/A"), .combinationalLoop(pin: "i/Y"), .combinationalLoop(pin: "j/A"), .combinationalLoop(pin: "j/Y")]
            .contains(error(design("a = i.Y j.A\nb = j.Y i.A"))))
        let plain = design("a = ck i.A")
        #expect(error(plain, "create_clock -period 1 [get_ports none]") == .unknownObject("none"))
        #expect(error(plain, "current_design other") == .differentDesign(constraints: "other", netlist: "top"))
        #expect(error(plain, "create_clock -name a -period 1\ncreate_clock -name b -period 1.0001") == .clocksWithoutCommonPeriod("a", "b"))
        let resolved = try analyzer(plain, Self.clock)
        var open = WireEstimate()
        open.appendNet([])
        #expect(throws: SetupAnalysisError.self) { try resolved.report(for: open) }
        #expect(throws: SetupAnalysisError.self) { try resolved.report(for: WireEstimate()) }
    }
}
