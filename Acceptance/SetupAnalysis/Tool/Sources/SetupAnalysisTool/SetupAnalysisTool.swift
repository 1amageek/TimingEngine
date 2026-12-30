import Foundation
import SetupAnalysis
import TimingCore

/// Writes the slacks of a netlist and its wires as SPEF.
///
/// Arguments: netlist, SDC, Liberty files separated by commas, ohm and farad for each micrometer, output, and
/// optionally the trees of the nets. Without trees the wires have pseudorandom lengths.
@main struct SetupAnalysisTool {
    static func main() throws {
        let a = CommandLine.arguments
        var clock = ContinuousClock.now
        func lap(_ s: String) { let n = ContinuousClock.now; FileHandle.standardError.write(Data("\(s) \(n - clock)\n".utf8)); clock = n }
        var ports: [SetupNetlist.Port] = [], instances: [SetupNetlist.Instance] = [], nets: [SetupNetlist.Net] = [], top = ""
        for line in try String(contentsOfFile: a[1], encoding: .utf8).split(separator: "\n") {
            let f = line.split(separator: "\t").map(String.init)
            switch f[0] {
            case "D": top = f[1]
            case "P": ports.append(.init(name: f[1], direction: f[2] == "input" ? .input : .output))
            case "I": instances.append(.init(name: f[1], cell: f[2]))
            default: nets.append(.init(name: f[1], terminals: f.dropFirst(2).map { t in
                let g = t.split(separator: " ").map(String.init)
                return g[0] == "P" ? .port(Int(g[1])!) : .pin(instance: Int(g[1])!, name: g[2]) }))
            }
        }
        let netlist = SetupNetlist(name: top, ports: ports, instances: instances, nets: nets)
        lap("netlist")
        let used = Set(instances.map(\.cell))
        let views = try a[3].split(separator: ",").map { try LibertyParser().timingView(of: Data(contentsOf: URL(filePath: String($0))), cells: used) }
        lap("views")
        if a[6] == "census" {
            for view in views { for (name, cell) in view.cells {
                print("CENSUS", view.library, name, Set(cell.arcs.map(\.line)).count, Set(cell.checks.map(\.line)).count, cell.omitted.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ","))
            } }
            return
        }
        let constraints = try SetupConstraints(sdc: Data(contentsOf: URL(filePath: a[2])), timeUnit: views[0].timeUnit, capacitanceUnit: views[0].capacitanceUnit)
        let analyzer = try SetupAnalyzer(netlist: netlist, views: views, constraints: constraints)
        lap("analyzer")
        let r = Double(a[4])!, c = Double(a[5])!
        var wires = WireEstimate(), state: UInt64 = 1
        func length() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let u = Double(state >> 40) / Double(1 << 24)
            return 5 * exp(u * 3.5) // 5 to 165 micron
        }
        var spef = "*SPEF \"IEEE 1481-1998\"\n*DESIGN \"\(top)\"\n*DATE \"x\"\n*VENDOR \"x\"\n*PROGRAM \"x\"\n*VERSION \"x\"\n*DESIGN_FLOW \"x\"\n*DIVIDER /\n*DELIMITER :\n*BUS_DELIMITER []\n*T_UNIT 1 NS\n*C_UNIT 1 FF\n*R_UNIT 1 OHM\n*L_UNIT 1 HENRY\n\n"
        func escaped(_ s: String) -> String { s.map { $0.isLetter || $0.isNumber || $0 == "_" ? String($0) : "\\\($0)" }.joined() }
        let trees = a.count > 7 ? try String(contentsOfFile: a[7], encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false) : []
        for (number, net) in nets.enumerated() {
            let names = net.terminals.map { t -> String in switch t { case .port(let p): return ports[p].name; case .pin(let i, let n): return escaped(instances[i].name) + ":" + n } }
            var segments: [WireEstimate.Segment] = []
            var caps = [Double](repeating: 0, count: names.count)
            if !trees.isEmpty { for edge in trees[number].split(separator: "\t") {
                let f = edge.split(separator: " "), l = Double(f[2])!, from = Int(f[0])!, to = Int(f[1])!
                segments.append(.init(from: from, to: to, resistance: r * l, capacitance: c * l))
                caps[from] += c * l / 2; caps[to] += c * l / 2
            } } else { for index in names.indices.dropFirst() {
                let l = length(), from = Int((state >> 20) % UInt64(index))
                segments.append(.init(from: from, to: index, resistance: r * l, capacitance: c * l))
                caps[from] += c * l / 2; caps[index] += c * l / 2
            } }
            wires.appendNet(segments)
            guard names.count > 1 else { continue }
            spef += "*D_NET \(escaped(net.name)) \(caps.reduce(0, +) * 1e15)\n*CONN\n"
            for (i, t) in net.terminals.enumerated() { if case .port(let p) = t { spef += "*P \(names[i]) \(ports[p].direction == .input ? "I" : "O")\n" } else { spef += "*I \(names[i]) B\n" } }
            spef += "*CAP\n"; for (i, v) in caps.enumerated() { spef += "\(i + 1) \(names[i]) \(v * 1e15)\n" }
            spef += "*RES\n"; for (i, s) in segments.enumerated() { spef += "\(i + 1) \(names[s.from]) \(names[s.to]) \(s.resistance)\n" }
            spef += "*END\n\n"
        }
        lap("wires")
        let report = try analyzer.report(for: wires)
        lap("report")
        for _ in 0..<4 { _ = try analyzer.report(for: wires) }
        lap("4 more")
        try Data(spef.utf8).write(to: URL(filePath: a[6] + ".spef"))
        try Data(report.endpoints.map { "\($0.name)\t\($0.slack * 1e9)\t\($0.kind)\t\($0.launchClock)\t\($0.captureClock)" }.joined(separator: "\n").utf8).write(to: URL(filePath: a[6] + ".mine"))
        print(a[6].split(separator: "/").last!, "worst", report.worstSlack! * 1e9, "total", report.totalNegativeSlack * 1e9, "endpoints", report.endpoints.count, "unconstrained", report.unconstrainedEndpoints.count, "worst net", report.netSlacks.compactMap { $0 }.min()! * 1e9)
    }
}
