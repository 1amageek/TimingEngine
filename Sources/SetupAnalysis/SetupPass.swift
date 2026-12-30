import TimingCore

/// The values of one analysis.
struct SetupPass {
    private let analyzer: SetupAnalyzer
    private let eventCount: Int
    /// What each driving pin sees, for each edge.
    private var loads: [WireLoad]
    /// The Elmore delay to each other pin, for each edge.
    private var timeConstants: [Double]
    private var slews: [Double]
    /// Delay of the wire to each pin, for each edge.
    private var wireDelays: [Double]
    /// Delay of each arc for each edge of the output and of the input.
    private var arcDelays: [Double]
    /// Latest arrival after each launching edge, for each edge of a pin.
    private var arrivals: [Double]
    /// Latest permitted arrival in the same terms.
    private var requirements: [Double]

    init(_ analyzer: SetupAnalyzer) {
        self.analyzer = analyzer
        eventCount = analyzer.events.count
        let count = analyzer.pinCount * 2
        loads = .init(repeating: .init(), count: count)
        timeConstants = .init(repeating: 0, count: count)
        slews = .init(repeating: 0, count: count)
        wireDelays = .init(repeating: 0, count: count)
        arcDelays = .init(repeating: 0, count: analyzer.arcs.count * 4)
        arrivals = .init(repeating: -.infinity, count: count * eventCount)
        requirements = .init(repeating: .infinity, count: count * eventCount)
    }

    // MARK: - Wires

    mutating func loadWires(_ wires: WireEstimate) throws {
        let netlist = analyzer.netlist
        guard wires.netCount == netlist.nets.count else {
            throw SetupAnalysisError.invalidWires(net: netlist.name, reason: "The estimate has \(wires.netCount) nets, the netlist \(netlist.nets.count).")
        }
        // For each terminal: capacitance of the wires, segments that touch it, and the walk from the driver.
        var capacitances: [Double] = [], degrees: [Int] = [], neighbors: [Int] = []
        var walk: [Int] = [], parents: [Int] = [], resistances: [Double] = [], below: [Double] = [], delays: [Double] = [], owns: [Double] = [], seconds: [Double] = []
        for net in netlist.nets.indices {
            let segments = wires.segments(of: net), start = Int(analyzer.netStarts[net]), count = Int(analyzer.netStarts[net + 1]) - start
            func fail(_ reason: String) -> SetupAnalysisError { .invalidWires(net: netlist.nets[net].name, reason: reason) }
            guard segments.count == max(count - 1, 0) else { throw fail("A tree over \(count) terminals has \(max(count - 1, 0)) segments, not \(segments.count).") }
            capacitances.removeAll(keepingCapacity: true)
            capacitances.append(contentsOf: repeatElement(0, count: count))
            degrees.removeAll(keepingCapacity: true)
            degrees.append(contentsOf: repeatElement(0, count: count + 1))
            var total = 0.0
            for segment in segments {
                guard (0..<count).contains(segment.from), (0..<count).contains(segment.to), segment.from != segment.to else { throw fail("A segment does not join two terminals.") }
                guard segment.resistance >= 0, segment.capacitance >= 0, segment.resistance.isFinite, segment.capacitance.isFinite else {
                    throw fail("A resistance or capacitance is negative or not finite.")
                }
                capacitances[segment.from] += segment.capacitance / 2
                capacitances[segment.to] += segment.capacitance / 2
                degrees[segment.from + 1] += 1
                degrees[segment.to + 1] += 1
                total += segment.capacitance
            }
            for index in 0..<count { degrees[index + 1] += degrees[index] }
            neighbors.removeAll(keepingCapacity: true)
            neighbors.append(contentsOf: repeatElement(0, count: segments.count * 2))
            var positions = degrees
            for index in segments.indices {
                for end in [segments[index].from, segments[index].to] {
                    neighbors[positions[end]] = index
                    positions[end] += 1
                }
            }
            let driver = analyzer.drivers[net] >= 0 ? Int(analyzer.pinPositions[Int(analyzer.drivers[net])]) : 0
            guard count > 0 else { continue }
            walk.removeAll(keepingCapacity: true)
            walk.append(driver)
            parents.removeAll(keepingCapacity: true)
            parents.append(contentsOf: repeatElement(-1, count: count))
            parents[driver] = driver
            resistances.removeAll(keepingCapacity: true)
            resistances.append(contentsOf: repeatElement(0, count: count))
            var head = 0
            while head < walk.count {
                let node = walk[head]
                head += 1
                for index in neighbors[degrees[node]..<degrees[node + 1]] {
                    let segment = segments[index], other = segment.from == node ? segment.to : segment.from
                    guard parents[other] < 0 else { continue }
                    parents[other] = node
                    resistances[other] = segment.resistance
                    walk.append(other)
                }
            }
            guard walk.count == count else { throw fail("The segments do not join all terminals.") }
            guard analyzer.drivers[net] >= 0 else { continue }
            for edge in 0...1 {
                var load = total
                below.removeAll(keepingCapacity: true)
                for position in 0..<count {
                    // The own capacitance of a driving pin is part of its delay tables.
                    let own = position == driver ? 0 : analyzer.capacitances[Int(analyzer.netPins[start + position]) * 2 + edge]
                    load += own
                    below.append(capacitances[position] + own)
                }
                // The moments of the current into the tree need the capacitance of each terminal alone as well.
                owns.removeAll(keepingCapacity: true)
                owns.append(contentsOf: below)
                for node in walk.dropFirst().reversed() { below[parents[node]] += below[node] }
                delays.removeAll(keepingCapacity: true)
                delays.append(contentsOf: repeatElement(0, count: count))
                for node in walk.dropFirst() {
                    delays[node] = delays[parents[node]] + resistances[node] * below[node]
                    timeConstants[Int(analyzer.netPins[start + node]) * 2 + edge] = delays[node]
                }
                var first = 0.0, second = 0.0
                seconds.removeAll(keepingCapacity: true)
                for node in 0..<count { seconds.append(owns[node] * delays[node]) }
                for node in walk.dropFirst().reversed() { seconds[parents[node]] += seconds[node] }
                first = seconds[driver]
                for node in walk.dropFirst() {
                    // From here on the entry of a node holds its second moment.
                    let moment = resistances[node] * seconds[node] + (parents[node] == driver ? 0 : seconds[parents[node]])
                    seconds[node] = moment
                    second += owns[node] * moment
                }
                loads[Int(analyzer.drivers[net]) * 2 + edge] = .init(total: load, firstMoment: first, secondMoment: second)
            }
        }
    }

    // MARK: - Arrivals

    mutating func propagateArrivals() throws {
        for input in analyzer.inputArrivals {
            let index = input.value * eventCount + input.event
            arrivals[index] = max(arrivals[index], input.arrival)
        }
        for (step, pin) in analyzer.order.lazy.map({ Int($0) }).enumerated() {
            if step & 0xfff == 0 { try Task.checkCancellation() }
            let net = Int(analyzer.pinNets[pin])
            if net >= 0, analyzer.drivers[net] >= 0, Int(analyzer.drivers[net]) != pin {
                receive(pin, from: Int(analyzer.drivers[net]))
            } else {
                for arc in Int(analyzer.arcStarts[pin])..<Int(analyzer.arcStarts[pin + 1]) { propagate(arc) }
            }
            for value in pin * 2...pin * 2 + 1 { if let fixed = analyzer.fixedSlews[value] { slews[value] = fixed } }
        }
    }

    private mutating func receive(_ pin: Int, from driver: Int) {
        let source = analyzer.thresholds[Int(analyzer.pinViews[driver])], sink = analyzer.thresholds[Int(analyzer.pinViews[pin])]
        for edge in [TimingEdge.rise, .fall] {
            let value = pin * 2 + edge.offset, origin = driver * 2 + edge.offset
            let response = WireResponse.evaluate(slew: slews[origin], timeConstant: timeConstants[value], edge: edge,
                                                 driver: edge == .rise ? source.rise : source.fall, sink: edge == .rise ? sink.rise : sink.fall)
            wireDelays[value] = response.delay
            slews[value] = response.slew
            for event in 0..<eventCount { arrivals[value * eventCount + event] = arrivals[origin * eventCount + event] + response.delay }
        }
    }

    /// The stated transition of the clocks at a pin. Zero at a pin that no clock reaches.
    private func clockSlew(_ value: Int) -> Double {
        var slew = 0.0
        ClockEvents.forEach(analyzer.clockMasks[value]) { slew = max(slew, analyzer.events.clocks[$0 / 2].transition) }
        return slew
    }

    private mutating func propagate(_ index: Int) {
        let arc = analyzer.arcs[index], facts = analyzer.masters[Int(arc.master)].arcs[Int(arc.index)]
        for output in 0...1 {
            guard let transfer = output == 0 ? facts.transfers.0 : facts.transfers.1 else { continue }
            let target = Int(arc.to) * 2 + output
            for input in 0...1 where Self.canStart(arc.launch, input: input, output: output) {
                let source = Int(arc.from) * 2 + input
                let isLaunch = if case .edge = arc.launch { true } else { false }
                let slew = isLaunch ? clockSlew(source) : slews[source]
                let view = analyzer.thresholds[Int(analyzer.pinViews[Int(arc.to)])]
                let driven = loads[target].drive(output == 0 ? view.rise : view.fall, edge: output == 0 ? .rise : .fall) {
                    analyzer.tables.value(transfer.delay, slew, $0)
                } transition: {
                    analyzer.tables.value(transfer.transition, slew, $0)
                }
                let delay = driven.delay
                slews[target] = max(slews[target], driven.transition)
                arcDelays[index * 4 + output * 2 + input] = delay
                if isLaunch {
                    ClockEvents.forEach(analyzer.clockMasks[source]) { event in
                        raise(target, event, analyzer.events.latency(event) + delay)
                    }
                } else if arc.latch >= 0 {
                    borrow(analyzer.checks[Int(arc.latch)], source) { capture, launch, open in
                        raise(target, capture, analyzer.events.latency(capture) + arrivals[source * eventCount + launch] - open + delay)
                    }
                } else {
                    for event in 0..<eventCount { raise(target, event, arrivals[source * eventCount + event] + delay) }
                }
            }
        }
    }

    private mutating func raise(_ value: Int, _ event: Int, _ arrival: Double) {
        let index = value * eventCount + event
        if arrival > arrivals[index] { arrivals[index] = arrival }
    }

    static func canStart(_ launch: LibertyTimingView.Launch, input: Int, output: Int) -> Bool {
        switch launch {
        case .edge(let edge): edge.offset == input
        case .change(.positiveUnate): input == output
        case .change(.negativeUnate): input != output
        case .change(.nonUnate): true
        }
    }

    /// Calls `body` with each pair of edges for which the data at a latch arrives after it opens, and the opening time.
    private func borrow(_ check: SetupAnalyzer.Check, _ value: Int, _ body: (_ capture: Int, _ launch: Int, _ open: Double) -> Void) {
        ClockEvents.forEach(analyzer.clockMasks[Int(check.clock) * 2 + check.edge.inverted.offset]) { capture in
            for launch in 0..<eventCount {
                let open = analyzer.events.separation(from: launch, to: capture) + analyzer.events.latency(capture)
                if arrivals[value * eventCount + launch] > open { body(capture, launch, open) }
            }
        }
    }

    // MARK: - Endpoints

    /// The worst slack found at one pin.
    struct Endpoint {
        var slack = Double.infinity
        var kind = SetupReport.EndpointKind.setup
        var launch = 0
        var capture = 0
    }

    /// Returns the worst slack of each checked pin and records the requirements.
    mutating func checkEndpoints() -> [Int: Endpoint] {
        var endpoints: [Int: Endpoint] = [:]
        func record(_ pin: Int, _ value: Int, _ kind: SetupReport.EndpointKind, _ launch: Int, _ capture: Int, _ arrival: Double, _ slack: Double) {
            // Infinite arrivals belong to edges that never occur.
            guard arrival > -.infinity else { return }
            let index = value * eventCount + launch
            requirements[index] = min(requirements[index], arrival + slack)
            if slack < endpoints[pin]?.slack ?? .infinity { endpoints[pin] = .init(slack: slack, kind: kind, launch: launch, capture: capture) }
        }
        let events = analyzer.events
        for check in analyzer.checks {
            let pin = Int(check.pin), isLatch = check.kind == .latch
            let clock = Int(check.clock) * 2 + check.edge.offset
            // A latch captures at the edge that opens it and may borrow until it closes.
            let capturing = isLatch ? Int(check.clock) * 2 + check.edge.inverted.offset : clock
            for edge in 0...1 {
                let value = pin * 2 + edge
                var margin = 0.0
                if check.kind != .gatedClock {
                    guard let table = edge == 0 ? check.tables.0 : check.tables.1 else { continue }
                    margin = analyzer.tables.value(table, slews[value], clockSlew(clock))
                }
                ClockEvents.forEach(analyzer.clockMasks[capturing]) { capture in
                    for launch in 0..<eventCount {
                        var arrival = arrivals[value * eventCount + launch]
                        // The clock itself can be the data.
                        if analyzer.clockMasks[value] & 1 << launch != 0 { arrival = max(arrival, events.latency(launch)) }
                        let time = events.separation(from: launch, to: capture) + events.latency(capture)
                        let uncertainty = events.clocks[capture / 2].uncertainty
                        guard isLatch else {
                            record(pin, value, check.kind, launch, capture, arrival, time - uncertainty - margin - arrival)
                            continue
                        }
                        let period = events.clocks[capture / 2]
                        let high = period.fallTime - period.riseTime
                        let open = capture % 2 == 0 ? high : period.period - high
                        let limit = max(open - margin - uncertainty, 0)
                        let slack = arrival <= time ? time - arrival : min(0, time + limit - arrival)
                        // The slack of a borrowing path continues at the output, so only the limit applies here.
                        record(pin, value, check.kind, launch, capture, arrival, slack)
                        if arrival > time { requirements[value * eventCount + launch] = time + limit }
                    }
                }
            }
        }
        for check in analyzer.outputChecks {
            for edge in [TimingEdge.rise, .fall] {
                guard let delay = check.delay[edge] else { continue }
                let pin = Int(check.pin), value = pin * 2 + edge.offset
                for launch in 0..<eventCount {
                    var arrival = arrivals[value * eventCount + launch]
                    if analyzer.clockMasks[value] & 1 << launch != 0 { arrival = max(arrival, events.latency(launch)) }
                    let time = events.separation(from: launch, to: check.event) + events.latency(check.event)
                    record(pin, value, .output, launch, check.event, arrival, time - events.clocks[check.event / 2].uncertainty - delay - arrival)
                }
            }
        }
        return endpoints
    }

    // MARK: - Requirements

    mutating func propagateRequirements() throws {
        for (step, pin) in analyzer.order.reversed().lazy.map({ Int($0) }).enumerated() {
            if step & 0xfff == 0 { try Task.checkCancellation() }
            let net = Int(analyzer.pinNets[pin])
            if net >= 0, analyzer.drivers[net] >= 0, Int(analyzer.drivers[net]) != pin {
                let driver = Int(analyzer.drivers[net])
                for edge in 0...1 {
                    for event in 0..<eventCount {
                        lower(driver * 2 + edge, event, requirements[(pin * 2 + edge) * eventCount + event] - wireDelays[pin * 2 + edge])
                    }
                }
                continue
            }
            for index in Int(analyzer.arcStarts[pin])..<Int(analyzer.arcStarts[pin + 1]) {
                let arc = analyzer.arcs[index], facts = analyzer.masters[Int(arc.master)].arcs[Int(arc.index)]
                guard case .change = arc.launch else { continue }
                for output in 0...1 where (output == 0 ? facts.transfers.0 : facts.transfers.1) != nil {
                    for input in 0...1 where Self.canStart(arc.launch, input: input, output: output) {
                        let source = Int(arc.from) * 2 + input, target = (pin * 2 + output) * eventCount
                        let delay = arcDelays[index * 4 + output * 2 + input]
                        if arc.latch >= 0 {
                            borrow(analyzer.checks[Int(arc.latch)], source) { capture, launch, open in
                                lower(source, launch, requirements[target + capture] - delay - analyzer.events.latency(capture) + open)
                            }
                        } else {
                            for event in 0..<eventCount { lower(source, event, requirements[target + event] - delay) }
                        }
                    }
                }
            }
        }
    }

    private mutating func lower(_ value: Int, _ event: Int, _ requirement: Double) {
        let index = value * eventCount + event
        if requirement < requirements[index] { requirements[index] = requirement }
    }

    // MARK: - Result

    func report(_ endpoints: [Int: Endpoint]) -> SetupReport {
        let clocks = analyzer.events.clocks
        let found = endpoints.keys.sorted().map { pin -> SetupReport.Endpoint in
            let endpoint = endpoints[pin, default: .init()]
            return .init(name: analyzer.name(of: pin), kind: endpoint.kind, slack: endpoint.slack,
                         launchClock: clocks[endpoint.launch / 2].name, captureClock: clocks[endpoint.capture / 2].name)
        }
        let slacks = analyzer.drivers.map { driver -> Double? in
            guard driver >= 0 else { return nil }
            var slack = Double.infinity
            for index in Int(driver) * 2 * eventCount..<(Int(driver) + 1) * 2 * eventCount where arrivals[index] > -.infinity {
                slack = min(slack, requirements[index] - arrivals[index])
            }
            return slack < .infinity ? slack : nil
        }
        return .init(endpoints: found, unconstrainedEndpoints: analyzer.observedPins.filter { endpoints[Int($0)] == nil }.map { analyzer.name(of: Int($0)) },
                     netSlacks: slacks)
    }
}
