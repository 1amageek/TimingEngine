import TimingCore

/// A library cell with its tables in the buffer of the design.
struct SetupMaster: Sendable {
    struct Transfer: Sendable {
        let delay: TableBuffer.Reference
        let transition: TableBuffer.Reference
    }

    struct Arc: Sendable {
        let from: Int
        let to: Int
        let launch: LibertyTimingView.Launch
        let condition: LibertyBooleanFunctionFacts?
        /// For the rising and the falling edge of the output.
        let transfers: (Transfer?, Transfer?)
    }

    struct Check: Sendable {
        let kind: LibertyTimingView.CheckKind
        let constrained: Int
        let related: Int
        let edge: TimingEdge
        let condition: LibertyBooleanFunctionFacts?
        /// For the rising and the falling edge of the constrained pin.
        let tables: (TableBuffer.Reference?, TableBuffer.Reference?)
    }

    let view: Int
    let pins: [LibertyTimingView.Pin]
    let indices: [String: Int]
    let arcs: [Arc]
    let checks: [Check]
    let isLatch: Bool
    /// Whether the outputs depend on the inputs alone.
    let isCombinational: Bool

    init(_ cell: LibertyTimingView.Cell, view: Int, tables: inout TableBuffer) {
        func transfer(_ source: LibertyTimingView.Transfer?) -> Transfer? {
            source.map { .init(delay: tables.append($0.delay), transition: tables.append($0.transition)) }
        }
        self.view = view
        pins = cell.pins
        indices = Dictionary(uniqueKeysWithValues: cell.pins.enumerated().map { ($1.name, $0) })
        var arcs: [Arc] = []
        for arc in cell.arcs {
            arcs.append(.init(from: arc.from, to: arc.to, launch: arc.launch, condition: arc.condition,
                              transfers: (transfer(arc.rise), transfer(arc.fall))))
        }
        self.arcs = arcs
        var checks: [Check] = []
        for check in cell.checks {
            checks.append(.init(kind: check.kind, constrained: check.constrained, related: check.related, edge: check.edge,
                                condition: check.condition, tables: (check.rise.map { tables.append($0) }, check.fall.map { tables.append($0) })))
        }
        self.checks = checks
        isLatch = cell.isLatch
        isCombinational = cell.checks.isEmpty && cell.arcs.allSatisfy { if case .change = $0.launch { true } else { false } }
    }

    /// Returns the value of a function of the cell when `values` gives the constant pins.
    func value(of function: LibertyBooleanFunctionFacts, observing pin: Int? = nil, _ values: (Int) -> Bool?) -> PartialValue {
        function.partialValue { symbol in
            // A symbol that is not a pin is the state of the cell.
            guard let index = indices[symbol] else { return .unknown }
            if index == pin { return .observed }
            return values(index).map(PartialValue.known) ?? .unknown
        }
    }
}
