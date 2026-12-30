import Foundation

/// Converts the timing groups of a library to a view for setup analysis.
struct LibertyTimingViewBuilder {
    private let parser: LibertyParser
    private let library: LibertyNode
    private let timeUnit: Double
    private let capacitanceUnit: Double
    private let templates: LibertyMap<LibertyNode>
    private let defaultInputCapacitance: Double?

    init(parser: LibertyParser, library: LibertyNode) throws {
        self.parser = parser
        self.library = library
        let units = try parser.uniqueChild(library, named: "time_unit", required: false)
        timeUnit = try parser.unitScale(from: units?.value ?? "1ns", dimension: .time, line: (units ?? library).sourceLine)
        let load = try parser.uniqueChild(library, named: "capacitive_load_unit", required: true)
        capacitanceUnit = try parser.capacitanceScale(from: load)
        var templates = LibertyMap<LibertyNode>()
        for node in library.children where node.name == "lu_table_template" {
            guard let name = node.arguments.first, try templates.value(for: name, storage: nil) == nil else {
                throw Self.failure(node, "Table template has no name of its own.")
            }
            try templates.set(node, for: name, storage: nil)
        }
        self.templates = templates
        let node = try parser.uniqueChild(library, named: "default_input_pin_cap", required: false)
        defaultInputCapacitance = try node.map { try Self.number($0) }
    }

    func view(of names: Set<String>) throws -> LibertyTimingView {
        var cells: [String: LibertyTimingView.Cell] = [:]
        for node in library.children where node.name == "cell" {
            guard let name = node.arguments.first, names.contains(name) else { continue }
            guard cells[name] == nil else { throw Self.failure(node, "Cell \(name) is declared twice.") }
            cells[name] = try cell(node, name: name)
        }
        return .init(library: library.arguments.first ?? "", timeUnit: timeUnit, capacitanceUnit: capacitanceUnit,
                     rise: try thresholds("rise"), fall: try thresholds("fall"), cells: cells)
    }

    private func thresholds(_ edge: String) throws -> LibertyTimingView.Thresholds {
        func fraction(_ name: String, _ standard: Double) throws -> Double {
            guard let node = try parser.uniqueChild(library, named: name + "_threshold_pct_" + edge, required: false) else { return standard }
            let value = try Self.number(node) / 100
            guard value > 0, value < 1 else { throw Self.failure(node, "Threshold lies outside 0 to 100 percent.") }
            return value
        }
        let derate = try parser.uniqueChild(library, named: "slew_derate_from_library", required: false)
        let factor = try derate.map { try Self.number($0) } ?? 1
        // These are the defaults of the Liberty format.
        let result = LibertyTimingView.Thresholds(input: try fraction("input", 0.5), output: try fraction("output", 0.5),
            slewLower: try fraction("slew_lower", 0.2), slewUpper: try fraction("slew_upper", 0.8), slewDerate: factor)
        guard result.slewLower < result.slewUpper, factor > 0 else {
            throw Self.failure(derate ?? library, "Transition thresholds are not in order.")
        }
        return result
    }

    // MARK: - Pins

    /// The groups that state the attributes of one pin, from the most specific to the most general.
    private struct PinSource {
        let name: String
        var groups: [LibertyNode]

        func node(_ attribute: String) -> LibertyNode? {
            for group in groups { if let node = group.children.last(where: { $0.name == attribute }) { return node } }
            return nil
        }
    }

    private func pinSources(_ cell: LibertyNode) throws -> [PinSource] {
        var sources: [PinSource] = []
        var indices: [String: Int] = [:]
        func add(_ name: String, _ groups: [LibertyNode]) {
            if let index = indices[name] {
                sources[index].groups.insert(contentsOf: groups, at: 0)
            } else {
                indices[name] = sources.count
                sources.append(.init(name: name, groups: groups))
            }
        }
        for node in cell.children {
            switch node.name {
            case "pin":
                for name in try names(node) { add(name, [node]) }
            case "bus":
                guard let bus = node.arguments.first, node.arguments.count == 1 else { throw Self.failure(node, "Bus has no single name.") }
                for bit in try bits(node, of: cell) { add("\(bus)[\(bit)]", [node]) }
                for pin in node.children where pin.name == "pin" {
                    for name in try names(pin) {
                        guard indices[name] != nil else { throw Self.failure(pin, "Pin \(name) is not a bit of bus \(bus).") }
                        add(name, [pin])
                    }
                }
            case "bundle":
                guard let members = try parser.uniqueChild(node, named: "members", required: true) else { continue }
                for name in try names(members) { add(name, [node]) }
                for pin in node.children where pin.name == "pin" {
                    for name in try names(pin) { add(name, [pin]) }
                }
            default: continue
            }
        }
        return sources
    }

    /// The names of a pin group, with ranges such as `A[7:0]` resolved to bits.
    private func names(_ node: LibertyNode) throws -> [String] {
        // The grammar returns the parts of an unquoted range with a space after the colon.
        let words = node.arguments.flatMap {
            $0.replacingOccurrences(of: ": ", with: ":").split(whereSeparator: \.isWhitespace).map(String.init)
        }
        guard !words.isEmpty else { throw Self.failure(node, "Pin has no name.") }
        return try words.flatMap { word -> [String] in
            guard let open = word.lastIndex(of: "["), word.hasSuffix("]"), let colon = word[open...].firstIndex(of: ":") else { return [word] }
            guard let first = Int(word[word.index(after: open)..<colon]),
                  let last = Int(word[word.index(after: colon)..<word.index(before: word.endIndex)]) else {
                throw Self.failure(node, "Pin range \(word) is invalid.")
            }
            return Self.range(first, last).map { "\(word[..<open])[\($0)]" }
        }
    }

    private func bits(_ bus: LibertyNode, of cell: LibertyNode) throws -> [Int] {
        for owner in [cell, library] {
            if let style = try owner.attribute(named: "bus_naming_style"), style != "%s[%d]" {
                throw TimingError.unsupportedSemantic(format: "Liberty", semantic: "bus_naming_style \(style)")
            }
        }
        guard let type = try bus.attribute(named: "bus_type"),
              let node = (cell.children + library.children).first(where: { $0.name == "type" && $0.arguments.first == type }) else {
            throw Self.failure(bus, "Bus has no declared type.")
        }
        guard let from = try parser.uniqueChild(node, named: "bit_from", required: true),
              let to = try parser.uniqueChild(node, named: "bit_to", required: true),
              let first = from.value.flatMap(Int.init), let last = to.value.flatMap(Int.init),
              abs(first) <= 1 << 20, abs(last) <= 1 << 20 else {
            throw Self.failure(node, "Bus type has no valid range.")
        }
        return Self.range(first, last)
    }

    private static func range(_ first: Int, _ last: Int) -> [Int] {
        first <= last ? Array(first...last) : Array((last...first).reversed())
    }

    private func pin(_ source: PinSource) throws -> LibertyTimingView.Pin {
        let owner = source.groups[0]
        guard let text = source.node("direction")?.value, let direction = TimingPin.Direction(rawValue: text) else {
            throw Self.failure(owner, "Pin \(source.name) has no valid direction.")
        }
        func capacitance(_ edge: String) throws -> Double {
            if let node = source.node(edge + "_capacitance_range") {
                let limits = try parser.values(from: node.arguments, field: node.name, line: node.sourceLine)
                guard limits.count == 2, limits[0] <= limits[1], limits[0] >= 0 else { throw Self.failure(node, "Capacitance range is invalid.") }
                return limits[1] * capacitanceUnit
            }
            guard let node = source.node(edge + "_capacitance") ?? source.node("capacitance") else {
                if direction != .input && direction != .bidirectional { return 0 }
                guard let defaultInputCapacitance else { throw Self.failure(owner, "Pin \(source.name) has no capacitance.") }
                return defaultInputCapacitance * capacitanceUnit
            }
            let value = try Self.number(node)
            guard value >= 0 else { throw Self.failure(node, "Capacitance is negative.") }
            return value * capacitanceUnit
        }
        return .init(name: source.name, direction: direction, riseCapacitance: try capacitance("rise"), fallCapacitance: try capacitance("fall"),
                     function: try source.node("function").flatMap(expression))
    }

    private func expression(_ node: LibertyNode) throws -> LibertyBooleanFunctionFacts? {
        guard case .normalized(let facts) = try LibertyBooleanNormalizer.normalize(node, storage: nil, maximumNesting: nil).content else { return nil }
        return facts
    }

    // MARK: - Timing groups

    private func cell(_ node: LibertyNode, name: String) throws -> LibertyTimingView.Cell {
        let sources = try pinSources(node)
        let indices = Dictionary(uniqueKeysWithValues: sources.enumerated().map { ($1.name, $0) })
        var arcs: [LibertyTimingView.Arc] = []
        var checks: [LibertyTimingView.Check] = []
        for (target, source) in sources.enumerated() {
            for group in source.groups {
                for timing in group.children where timing.name == "timing" {
                    try add(timing, cell: name, target: target, indices: indices, arcs: &arcs, checks: &checks)
                }
            }
        }
        return .init(name: name, pins: try sources.map(pin), arcs: arcs, checks: checks,
                     isLatch: node.children.contains { $0.name == "latch" }, omitted: try omittedGroups(node))
    }

    /// Timing groups that do not limit the latest arrival at a register or port.
    private static let omittedTypes: Set = ["hold_rising", "hold_falling", "removal_rising", "removal_falling", "clear", "preset", "min_pulse_width", "minimum_period"]

    /// Counts the omitted groups of a cell. A group that holds for several bits counts once.
    private func omittedGroups(_ node: LibertyNode) throws -> [String: Int] {
        var counts: [String: Int] = [:]
        for child in node.children {
            if child.name == "timing" {
                let type = try type(of: child)
                if Self.omittedTypes.contains(type) { counts[type, default: 0] += 1 }
            } else if ["pin", "bus", "bundle"].contains(child.name) {
                counts.merge(try omittedGroups(child), uniquingKeysWith: +)
            }
        }
        return counts
    }

    private func type(of timing: LibertyNode) throws -> String {
        try parser.uniqueChild(timing, named: "timing_type", required: false)?.value ?? "combinational"
    }

    private func add(_ timing: LibertyNode, cell: String, target: Int, indices: [String: Int],
                     arcs: inout [LibertyTimingView.Arc], checks: inout [LibertyTimingView.Check]) throws {
        let type = try type(of: timing)
        if Self.omittedTypes.contains(type) { return }
        for name in ["mode", "when_start", "when_end", "related_bus_pins", "related_bus_equivalent"] {
            if let node = try timing.child(named: name) { throw Self.unsupported(node, "\(name) in cell \(cell)") }
        }
        guard let related = try parser.uniqueChild(timing, named: "related_pin", required: false)?.value else {
            throw Self.failure(timing, "Timing group of cell \(cell) has no related pin.")
        }
        let origins = try related.split(whereSeparator: \.isWhitespace).map { word -> Int in
            guard let index = indices[String(word)] else { throw Self.failure(timing, "Related pin \(word) of cell \(cell) is not a pin.") }
            return index
        }
        guard !origins.isEmpty else { throw Self.failure(timing, "Timing group of cell \(cell) has no related pin.") }
        let condition = try timing.child(named: "when").flatMap(expression)
        if let (kind, edge) = Self.check(type) {
            let rise = try table(timing, "rise_constraint", isCheck: true), fall = try table(timing, "fall_constraint", isCheck: true)
            guard rise != nil || fall != nil else { throw Self.failure(timing, "Check of cell \(cell) has no table.") }
            for origin in origins {
                checks.append(.init(kind: kind, constrained: target, related: origin, edge: edge, condition: condition,
                                    rise: rise, fall: fall, line: timing.sourceLine))
            }
            return
        }
        let launch: LibertyTimingView.Launch
        var hasRise = true, hasFall = true
        switch type {
        case "combinational": launch = .change(try sense(timing))
        case "combinational_rise": launch = .change(try sense(timing)); hasFall = false
        case "combinational_fall": launch = .change(try sense(timing)); hasRise = false
        case "rising_edge": launch = .edge(.rise)
        case "falling_edge": launch = .edge(.fall)
        default: throw Self.unsupported(timing, "timing_type \(type) of cell \(cell)")
        }
        let rise = hasRise ? try transfer(timing, "rise") : nil, fall = hasFall ? try transfer(timing, "fall") : nil
        guard rise != nil || fall != nil else { throw Self.failure(timing, "Arc of cell \(cell) has no table.") }
        for origin in origins {
            arcs.append(.init(from: origin, to: target, launch: launch, condition: condition, rise: rise, fall: fall, line: timing.sourceLine))
        }
    }

    private static func check(_ type: String) -> (kind: LibertyTimingView.CheckKind, edge: TimingEdge)? {
        switch type {
        case "setup_rising": (.setup, .rise)
        case "setup_falling": (.setup, .fall)
        case "recovery_rising": (.recovery, .rise)
        case "recovery_falling": (.recovery, .fall)
        default: nil
        }
    }

    private func sense(_ timing: LibertyNode) throws -> TimingSense {
        guard let node = try parser.uniqueChild(timing, named: "timing_sense", required: false) else {
            // Without a stated sense both edges of the input can start both edges of the output.
            return .nonUnate
        }
        switch node.value {
        case "positive_unate": return .positiveUnate
        case "negative_unate": return .negativeUnate
        case "non_unate": return .nonUnate
        default: throw Self.failure(node, "Timing sense is invalid.")
        }
    }

    private func transfer(_ timing: LibertyNode, _ edge: String) throws -> LibertyTimingView.Transfer? {
        let delay = try table(timing, "cell_" + edge, isCheck: false), transition = try table(timing, edge + "_transition", isCheck: false)
        switch (delay, transition) {
        case (nil, nil): return nil
        case (let delay?, let transition?): return .init(delay: delay, transition: transition)
        default: throw Self.failure(timing, "Delay and transition tables of the \(edge) edge are not both present.")
        }
    }

    private func table(_ timing: LibertyNode, _ name: String, isCheck: Bool) throws -> TimingLUT? {
        guard let node = try parser.uniqueChild(timing, named: name, required: false) else { return nil }
        let template = try node.arguments.first.flatMap { try templates.value(for: $0, storage: nil) }
        let variables = try [template?.attribute(named: "variable_1"), template?.attribute(named: "variable_2")].compactMap { $0 }
        let known: Set<String> = isCheck ? ["related_pin_transition", "constrained_pin_transition"] : ["input_net_transition", "total_output_net_capacitance"]
        guard Set(variables).isSubset(of: known), Set(variables).count == variables.count,
              try template?.child(named: "variable_3") == nil, try node.child(named: "index_3") == nil else {
            throw Self.unsupported(node, "variables of table \(name)")
        }
        if template == nil, let name = node.arguments.first, name != "scalar" { throw Self.failure(node, "Table template \(name) is not declared.") }
        return try parser.optionalTable(node: timing, name: name, scale: timeUnit, capacitanceScale: isCheck ? timeUnit : capacitanceUnit,
                                        templates: templates, constraintAxes: isCheck)
    }

    // MARK: - Facts

    private static func number(_ node: LibertyNode) throws -> Double {
        guard let value = node.value.flatMap(Double.init), value.isFinite else { throw failure(node, "\(node.name) is not a number.") }
        return value
    }

    private static func failure(_ node: LibertyNode, _ message: String) -> TimingError {
        .parseFailure(format: "Liberty", line: node.sourceLine, message: message)
    }

    private static func unsupported(_ node: LibertyNode, _ semantic: String) -> TimingError {
        .unsupportedSemantic(format: "Liberty", semantic: semantic + " at line \(node.sourceLine)")
    }
}
