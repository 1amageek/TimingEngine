import TimingCore

/// Computes setup slacks of one netlist at one corner for any wires.
///
/// Pins are numbered: those of the first instance in the order of its cell, those of the next, then the ports.
/// Values for each edge of a pin lie at `pin * 2` for the rising and `pin * 2 + 1` for the falling edge.
public struct SetupAnalyzer: Sendable {
    /// An arc of an instance.
    struct Arc: Sendable {
        let from: Int32
        let to: Int32
        let master: Int32
        let index: Int32
        let launch: LibertyTimingView.Launch
        /// The latch that borrows time on this arc, or -1.
        var latch: Int32 = -1
    }

    /// A check of an instance.
    struct Check: Sendable {
        let pin: Int32
        let clock: Int32
        /// The capturing edge at the clock pin. For a latch the edge that closes it.
        let edge: TimingEdge
        let tables: (TableBuffer.Reference?, TableBuffer.Reference?)
        let kind: SetupReport.EndpointKind
    }

    /// The requirement of an output delay.
    struct OutputCheck: Sendable {
        let pin: Int32
        let event: Int
        let delay: SetupConstraints.EdgeValues
    }

    let netlist: SetupNetlist
    let thresholds: [(rise: LibertyTimingView.Thresholds, fall: LibertyTimingView.Thresholds)]
    let events: ClockEvents
    private(set) var masters: [SetupMaster] = []
    private(set) var tables = TableBuffer()
    private(set) var instanceMasters: [Int32] = []
    /// The first pin of each instance, then that of the ports.
    private(set) var bases: [Int32] = []
    let pinCount: Int

    /// The net of each pin or -1, and its position in the terminals of the net.
    private(set) var pinNets: [Int32]
    private(set) var pinPositions: [Int32]
    /// The pins of net *n* lie from `netStarts[n]` in `netPins`.
    private(set) var netStarts: [Int32] = [0]
    private(set) var netPins: [Int32] = []
    /// The driving pin of each net or -1.
    private(set) var drivers: [Int32] = []
    /// Capacitance of each pin and port for each edge.
    private(set) var capacitances: [Double]
    /// The view whose thresholds apply at each pin.
    private(set) var pinViews: [Int32]

    /// The arcs into pin *p* lie from `arcStarts[p]`.
    private(set) var arcs: [Arc] = []
    private(set) var arcStarts: [Int32] = []
    /// All pins, each after the pins that it depends on.
    private(set) var order: [Int32] = []
    private(set) var clockMasks: [ClockEvents.Mask]
    private(set) var checks: [Check] = []
    private(set) var outputChecks: [OutputCheck] = []
    /// Pins that a check or the environment observes without a constant value.
    private(set) var observedPins: [Int32] = []

    private(set) var fixedSlews: [Double?]
    /// Pairs of a port edge and a clock edge with the arrival after that clock edge.
    private(set) var inputArrivals: [(value: Int, event: Int, arrival: Double)] = []

    /// Resolves `netlist` against `views` and `constraints`.
    ///
    /// - Throws: ``SetupAnalysisError`` for any object that is unknown, ambiguous or outside the analysis.
    public init(netlist: SetupNetlist, views: [LibertyTimingView], constraints: SetupConstraints) throws {
        self.netlist = netlist
        thresholds = views.map { ($0.rise, $0.fall) }
        events = try ClockEvents(constraints.clocks)
        if let design = constraints.design, design != netlist.name {
            throw SetupAnalysisError.differentDesign(constraints: design, netlist: netlist.name)
        }

        var masterIndices: [String: Int32] = [:]
        var base = 0
        for instance in netlist.instances {
            let master: Int32
            if let found = masterIndices[instance.cell] { master = found } else {
                let owners = views.indices.filter { views[$0].cells[instance.cell] != nil }
                guard owners.count <= 1 else { throw SetupAnalysisError.ambiguousCell(instance.cell) }
                guard let view = owners.first, let cell = views[view].cells[instance.cell] else {
                    throw SetupAnalysisError.undeclaredCell(instance: instance.name, cell: instance.cell)
                }
                master = Int32(masters.count)
                masterIndices[instance.cell] = master
                masters.append(.init(cell, view: view, tables: &tables))
            }
            instanceMasters.append(master)
            bases.append(Int32(base))
            base += masters[Int(master)].pins.count
        }
        bases.append(Int32(base))
        pinCount = base + netlist.ports.count
        pinNets = .init(repeating: -1, count: pinCount)
        pinPositions = .init(repeating: -1, count: pinCount)
        pinViews = .init(repeating: 0, count: pinCount)
        capacitances = .init(repeating: 0, count: pinCount * 2)
        clockMasks = .init(repeating: 0, count: pinCount * 2)
        fixedSlews = .init(repeating: nil, count: pinCount * 2)

        try connect()
        let constants = propagateConstants()
        addArcs(constants)
        try apply(constraints)
        propagateClocks()
        try sort()
        addChecks(constants)
    }

    // MARK: - Names

    var portBase: Int { Int(bases[netlist.instances.count]) }

    /// The instance that owns a pin below the ports.
    private func instance(of pin: Int) -> Int {
        var low = 0, high = netlist.instances.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if Int(bases[middle]) <= pin { low = middle } else { high = middle }
        }
        return low
    }

    func name(of pin: Int) -> String {
        if pin >= portBase { return netlist.ports[pin - portBase].name }
        let owner = instance(of: pin)
        return netlist.instances[owner].name + "/" + masters[Int(instanceMasters[owner])].pins[pin - Int(bases[owner])].name
    }

    // MARK: - Graph

    private mutating func connect() throws {
        for instance in netlist.instances.indices {
            let master = masters[Int(instanceMasters[instance])], base = Int(bases[instance])
            for (offset, pin) in master.pins.enumerated() {
                capacitances[(base + offset) * 2] = pin.riseCapacitance
                capacitances[(base + offset) * 2 + 1] = pin.fallCapacitance
                pinViews[base + offset] = Int32(master.view)
            }
        }
        for (index, net) in netlist.nets.enumerated() {
            var driver: Int32 = -1
            for (position, terminal) in net.terminals.enumerated() {
                let pin: Int, drives: Bool
                switch terminal {
                case .port(let port):
                    guard netlist.ports.indices.contains(port) else { throw SetupAnalysisError.unknownTerminal(net: net.name, terminal: "port \(port)") }
                    pin = portBase + port
                    drives = netlist.ports[port].direction == .input
                case .pin(let instance, let name):
                    guard netlist.instances.indices.contains(instance) else {
                        throw SetupAnalysisError.unknownTerminal(net: net.name, terminal: "instance \(instance)")
                    }
                    let master = masters[Int(instanceMasters[instance])]
                    guard let offset = master.indices[name] else {
                        throw SetupAnalysisError.unknownTerminal(net: net.name, terminal: netlist.instances[instance].name + "/" + name)
                    }
                    pin = Int(bases[instance]) + offset
                    switch master.pins[offset].direction {
                    case .input: drives = false
                    case .output: drives = true
                    default: throw SetupAnalysisError.unsupportedDirection(pin: self.name(of: pin))
                    }
                }
                guard pinNets[pin] < 0 else { throw SetupAnalysisError.repeatedTerminal(net: net.name, terminal: name(of: pin)) }
                pinNets[pin] = Int32(index)
                pinPositions[pin] = Int32(position)
                netPins.append(Int32(pin))
                if drives {
                    guard driver < 0 else { throw SetupAnalysisError.severalDrivers(net: net.name) }
                    driver = Int32(pin)
                }
            }
            drivers.append(driver)
            netStarts.append(Int32(netPins.count))
            // A port has the thresholds of the library at the other end of its net.
            let first = netPins[Int(netStarts[index])...].first { Int($0) < portBase }
            let view = driver >= 0 && Int(driver) < portBase ? pinViews[Int(driver)] : first.map { pinViews[Int($0)] } ?? 0
            for pin in netPins[Int(netStarts[index])...] where Int(pin) >= portBase { pinViews[Int(pin)] = view }
        }
    }

    /// Returns the constant value of each pin that has one.
    private func propagateConstants() -> [Bool?] {
        var constants: [Bool?] = .init(repeating: nil, count: pinCount)
        var queue = Array(netlist.instances.indices)
        var head = 0
        while head < queue.count {
            let instance = queue[head]
            head += 1
            let master = masters[Int(instanceMasters[instance])], base = Int(bases[instance])
            for (offset, pin) in master.pins.enumerated() where pin.direction == .output && constants[base + offset] == nil {
                guard let function = pin.function,
                      let value = master.value(of: function, { constants[base + $0] }).constant else { continue }
                constants[base + offset] = value
                let net = Int(pinNets[base + offset])
                guard net >= 0 else { continue }
                for sink in netPins[Int(netStarts[net])..<Int(netStarts[net + 1])] where Int(sink) != base + offset {
                    constants[Int(sink)] = value
                    if Int(sink) < portBase { queue.append(self.instance(of: Int(sink))) }
                }
            }
        }
        return constants
    }

    private mutating func addArcs(_ constants: [Bool?]) {
        var counts: [Int32] = .init(repeating: 0, count: pinCount + 1)
        var found: [Arc] = []
        for instance in netlist.instances.indices {
            let index = instanceMasters[instance], master = masters[Int(index)], base = Int(bases[instance])
            let hasConstants = master.pins.indices.contains { constants[base + $0] != nil }
            for (number, arc) in master.arcs.enumerated() {
                var launch = arc.launch
                if hasConstants {
                    guard constants[base + arc.from] == nil, constants[base + arc.to] == nil else { continue }
                    if let condition = arc.condition, master.value(of: condition, { constants[base + $0] }).constant == false { continue }
                    if case .change = launch, let function = master.pins[arc.to].function, master.isCombinational {
                        let value = master.value(of: function, observing: arc.from) { constants[base + $0] }
                        switch (value.follows, value.opposes) {
                        case (false, false): continue
                        case (true, false): launch = .change(.positiveUnate)
                        case (false, true): launch = .change(.negativeUnate)
                        case (true, true): break
                        }
                    }
                }
                found.append(.init(from: Int32(base + arc.from), to: Int32(base + arc.to), master: index, index: Int32(number), launch: launch))
                counts[base + arc.to + 1] += 1
            }
        }
        for pin in 0..<pinCount { counts[pin + 1] += counts[pin] }
        arcStarts = counts
        var positions = counts
        var sorted = found
        for arc in found {
            sorted[Int(positions[Int(arc.to)])] = arc
            positions[Int(arc.to)] += 1
        }
        arcs = sorted
    }

    private mutating func sort() throws {
        // A clock is ideal, so what an edge of it launches does not depend on the values at the clock pin.
        // Without this an enable of a gated clock would lie on a loop through the registers behind the gate.
        let dependencies = arcs.filter { if case .change = $0.launch { true } else { false } }
        var waiting: [Int32] = .init(repeating: 0, count: pinCount)
        for arc in dependencies { waiting[Int(arc.to)] += 1 }
        for (net, driver) in drivers.enumerated() where driver >= 0 {
            for pin in netPins[Int(netStarts[net])..<Int(netStarts[net + 1])] where pin != driver { waiting[Int(pin)] += 1 }
        }
        var outgoing: [Int32] = .init(repeating: 0, count: pinCount + 1)
        for arc in dependencies { outgoing[Int(arc.from) + 1] += 1 }
        for pin in 0..<pinCount { outgoing[pin + 1] += outgoing[pin] }
        var positions = outgoing, targets: [Int32] = .init(repeating: 0, count: dependencies.count)
        for arc in dependencies {
            targets[Int(positions[Int(arc.from)])] = arc.to
            positions[Int(arc.from)] += 1
        }
        order.reserveCapacity(pinCount)
        for pin in 0..<pinCount where waiting[pin] == 0 { order.append(Int32(pin)) }
        var head = 0
        func release(_ pin: Int32, _ order: inout [Int32]) {
            waiting[Int(pin)] -= 1
            if waiting[Int(pin)] == 0 { order.append(pin) }
        }
        while head < order.count {
            let pin = Int(order[head])
            head += 1
            for target in targets[Int(outgoing[pin])..<Int(outgoing[pin + 1])] { release(target, &order) }
            let net = Int(pinNets[pin])
            if net >= 0, Int(drivers[net]) == pin {
                for sink in netPins[Int(netStarts[net])..<Int(netStarts[net + 1])] where Int(sink) != pin { release(sink, &order) }
            }
        }
        guard order.count < pinCount, var pin = waiting.firstIndex(where: { $0 > 0 }) else { return }
        // Every remaining pin has a remaining predecessor, so walking back ends on a loop.
        for _ in 0..<pinCount {
            if let arc = arcs[Int(arcStarts[pin])..<Int(arcStarts[pin + 1])].first(where: { arc in
                if case .change = arc.launch { waiting[Int(arc.from)] > 0 } else { false }
            }) { pin = Int(arc.from) }
            else { pin = Int(drivers[Int(pinNets[pin])]) }
        }
        throw SetupAnalysisError.combinationalLoop(pin: name(of: pin))
    }

    // MARK: - Constraints

    private mutating func apply(_ constraints: SetupConstraints) throws {
        let base = portBase
        let ports = Dictionary(netlist.ports.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { first, _ in first })
        func port(_ name: String, _ direction: SetupNetlist.Direction) throws -> Int {
            guard let index = ports[name], netlist.ports[index].direction == direction else { throw SetupAnalysisError.unknownObject(name) }
            return base + index
        }
        func event(_ delay: SetupConstraints.PortDelay) throws -> Int {
            guard let clock = events.clocks.firstIndex(where: { $0.name == delay.clock }) else { throw SetupAnalysisError.unknownObject(delay.clock) }
            return ClockEvents.event(clock: clock, edge: delay.clockEdge)
        }
        for (index, clock) in events.clocks.enumerated() {
            guard let name = clock.port else { continue }
            let pin = try port(name, .input)
            for edge in [TimingEdge.rise, .fall] {
                clockMasks[pin * 2 + edge.offset] |= 1 << ClockEvents.event(clock: index, edge: edge)
            }
        }
        for delay in constraints.inputDelays {
            let pin = try port(delay.port, .input), event = try event(delay)
            for edge in [TimingEdge.rise, .fall] {
                if let value = delay.delay[edge] { inputArrivals.append((pin * 2 + edge.offset, event, events.latency(event) + value)) }
            }
        }
        for delay in constraints.outputDelays {
            outputChecks.append(.init(pin: Int32(try port(delay.port, .output)), event: try event(delay), delay: delay.delay))
        }
        for (name, load) in constraints.loads {
            let pin = try port(name, .output)
            capacitances[pin * 2] = load
            capacitances[pin * 2 + 1] = load
        }
        for (name, values) in constraints.inputTransitions { fix(try port(name, .input), values) }
        guard !constraints.assignedTransitions.isEmpty else { return }
        let instances = Dictionary(netlist.instances.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { first, _ in first })
        for (name, values) in constraints.assignedTransitions {
            if let index = ports[name] { fix(base + index, values); continue }
            // Names of instances can contain the separator, names of pins cannot.
            guard let slash = name.lastIndex(of: "/"), let instance = instances[String(name[..<slash])],
                  let offset = masters[Int(instanceMasters[instance])].indices[String(name[name.index(after: slash)...])] else {
                throw SetupAnalysisError.unknownObject(name)
            }
            fix(Int(bases[instance]) + offset, values)
        }
    }

    private mutating func fix(_ pin: Int, _ values: SetupConstraints.EdgeValues) {
        if let rise = values.rise { fixedSlews[pin * 2] = rise }
        if let fall = values.fall { fixedSlews[pin * 2 + 1] = fall }
    }

    /// Marks the pins that the clocks reach through wires and gates.
    private mutating func propagateClocks() {
        var queue = (portBase..<pinCount).filter(isClock)
        var head = 0
        func add(_ masks: (ClockEvents.Mask, ClockEvents.Mask), to pin: Int, _ clockMasks: inout [ClockEvents.Mask]) {
            let rise = clockMasks[pin * 2] | masks.0, fall = clockMasks[pin * 2 + 1] | masks.1
            guard rise != clockMasks[pin * 2] || fall != clockMasks[pin * 2 + 1] else { return }
            clockMasks[pin * 2] = rise
            clockMasks[pin * 2 + 1] = fall
            queue.append(pin)
        }
        // A pin returns to the queue only when its set grows, so the loop ends.
        while head < queue.count {
            let pin = queue[head], rise = clockMasks[pin * 2], fall = clockMasks[pin * 2 + 1]
            head += 1
            let net = Int(pinNets[pin])
            if net >= 0, Int(drivers[net]) == pin {
                for sink in netPins[Int(netStarts[net])..<Int(netStarts[net + 1])] where Int(sink) != pin { add((rise, fall), to: Int(sink), &clockMasks) }
            }
            guard pin < portBase else { continue }
            let owner = instance(of: pin)
            guard masters[Int(instanceMasters[owner])].isCombinational else { continue }
            for arc in arcs[Int(arcStarts[Int(bases[owner])])..<Int(arcStarts[Int(bases[owner + 1])])] where Int(arc.from) == pin {
                guard case .change(let sense) = arc.launch else { continue }
                if sense != .negativeUnate { add((rise, fall), to: Int(arc.to), &clockMasks) }
                if sense != .positiveUnate { add((fall, rise), to: Int(arc.to), &clockMasks) }
            }
        }
    }

    func isClock(_ pin: Int) -> Bool { clockMasks[pin * 2] | clockMasks[pin * 2 + 1] != 0 }

    private mutating func addChecks(_ constants: [Bool?]) {
        for instance in netlist.instances.indices {
            let master = masters[Int(instanceMasters[instance])], base = Int(bases[instance])
            for check in master.checks {
                let pin = base + check.constrained
                guard constants[pin] == nil else { continue }
                if observedPins.last != Int32(pin) { observedPins.append(Int32(pin)) }
                guard constants[base + check.related] == nil else { continue }
                if let condition = check.condition, master.value(of: condition, { constants[base + $0] }).constant == false { continue }
                let isLatch = master.isLatch && check.kind == .setup
                if isLatch {
                    for output in master.pins.indices {
                        for index in Int(arcStarts[base + output])..<Int(arcStarts[base + output + 1]) where Int(arcs[index].from) == pin {
                            arcs[index].latch = Int32(checks.count)
                        }
                    }
                }
                checks.append(.init(pin: Int32(pin), clock: Int32(base + check.related), edge: check.edge, tables: check.tables,
                                    kind: isLatch ? .latch : check.kind == .setup ? .setup : .recovery))
            }
            if master.isCombinational { addGatedClocks(master, base, constants) }
        }
        for (index, port) in netlist.ports.enumerated() where port.direction == .output && constants[portBase + index] == nil {
            observedPins.append(Int32(portBase + index))
        }
        outputChecks.removeAll { constants[Int($0.pin)] != nil }
        observedPins = Array(Set(observedPins)).sorted()
    }

    /// Adds checks of the inputs that open or close a gate in the path of a clock.
    private mutating func addGatedClocks(_ master: SetupMaster, _ base: Int, _ constants: [Bool?]) {
        for clock in master.pins.indices where master.pins[clock].direction == .input && isClock(base + clock) {
            for (output, pin) in master.pins.enumerated() where pin.direction == .output && isClock(base + output) {
                guard let function = pin.function else { continue }
                for level in [false, true] {
                    guard master.value(of: function, { $0 == clock ? level : constants[base + $0] }).constant != nil else { continue }
                    for enable in master.pins.indices where master.pins[enable].direction == .input && enable != clock
                        && constants[base + enable] == nil && !isClock(base + enable) {
                        let value = master.value(of: function, observing: enable) { constants[base + $0] }
                        guard value.follows || value.opposes else { continue }
                        checks.append(.init(pin: Int32(base + enable), clock: Int32(base + clock), edge: level ? .fall : .rise,
                                            tables: (nil, nil), kind: .gatedClock))
                    }
                }
            }
        }
    }
}

extension TimingEdge {
    /// The position of the value for this edge after that of the rising edge.
    var offset: Int { self == .rise ? 0 : 1 }
}
