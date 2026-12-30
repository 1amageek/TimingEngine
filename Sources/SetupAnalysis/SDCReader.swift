import TimingCore

/// Applies SDC commands to constraints.
struct SDCReader {
    let timeUnit: Double
    let capacitanceUnit: Double

    /// The options and positional words of a command.
    private struct Arguments {
        var flags: Set<String> = []
        var values: [String: SDCCommand.Word] = [:]
        var positional: [SDCCommand.Word] = []
    }

    mutating func apply(_ command: SDCCommand, to constraints: inout SetupConstraints) throws {
        switch command.name {
        case "current_design":
            let words = try arguments(command).positional
            guard words.count == 1, case .text(let name) = words[0] else { throw failure(command, "Expected the name of a design.") }
            constraints.design = name
        case "create_clock": try createClock(command, &constraints)
        case "set_clock_latency":
            // Different latencies for the launching and the capturing clock are not evaluated, so -max and -min fail.
            try setClocks(command, try arguments(command), &constraints) { $0.latency = $1 }
        case "set_clock_uncertainty":
            let arguments = try arguments(command, flags: ["-setup", "-hold"])
            try setClocks(command, arguments, &constraints) { $0.uncertainty = $1 }
        case "set_clock_transition":
            try setClocks(command, try arguments(command), &constraints) { $0.transition = $1 }
        case "set_input_delay": try setDelay(command, &constraints.inputDelays, clocks: constraints.clocks)
        case "set_output_delay": try setDelay(command, &constraints.outputDelays, clocks: constraints.clocks)
        case "set_input_transition": try setTransitions(command, queries: ["get_ports"], &constraints.inputTransitions)
        case "set_assigned_transition": try setTransitions(command, queries: ["get_ports", "get_pins"], &constraints.assignedTransitions)
        case "set_load":
            let arguments = try arguments(command, flags: ["-pin_load", "-max", "-min"])
            let value = try number(command, arguments) * capacitanceUnit
            guard value >= 0 else { throw failure(command, "A load is negative.") }
            guard !isEarliestOnly(arguments) else { return }
            for port in try objects(command, arguments, queries: ["get_ports"]) { constraints.loads[port] = value }
        default: throw SetupAnalysisError.unsupportedConstraint(line: command.line, semantic: command.name)
        }
    }

    private func createClock(_ command: SDCCommand, _ constraints: inout SetupConstraints) throws {
        let arguments = try arguments(command, options: ["-name", "-period", "-waveform"])
        guard let word = arguments.values["-period"], let period = numbers(word), period.count == 1, period[0] > 0 else {
            throw failure(command, "A clock needs a positive period.")
        }
        guard arguments.positional.count <= 1 else { throw failure(command, "Too many words.") }
        let ports = arguments.positional.isEmpty ? [] : try names(command, arguments.positional[0], queries: ["get_ports"])
        guard ports.count <= 1 else { throw SetupAnalysisError.unsupportedConstraint(line: command.line, semantic: "a clock with several ports") }
        var name = ports.first
        if let word = arguments.values["-name"] {
            guard case .text(let text) = word else { throw failure(command, "The name of the clock is not a word.") }
            name = text
        }
        guard let name else { throw failure(command, "A clock without a port needs a name.") }
        var edges = [0, period[0] / 2]
        if let word = arguments.values["-waveform"] {
            guard let values = numbers(word), values.count == 2, values[0] >= 0, values[0] < values[1], values[1] - values[0] < period[0],
                  values[1] <= period[0] else {
                throw failure(command, "The waveform is not one rising and one falling edge in the period.")
            }
            edges = values
        }
        guard !constraints.clocks.contains(where: { $0.name == name }) else { throw failure(command, "Clock \(name) exists already.") }
        if let port = ports.first, constraints.clocks.contains(where: { $0.port == port }) {
            throw SetupAnalysisError.unsupportedConstraint(line: command.line, semantic: "several clocks at port \(port)")
        }
        constraints.clocks.append(.init(name: name, port: ports.first, period: period[0] * timeUnit,
                                        riseTime: edges[0] * timeUnit, fallTime: edges[1] * timeUnit))
    }

    private func setClocks(_ command: SDCCommand, _ arguments: Arguments, _ constraints: inout SetupConstraints,
                           _ body: (inout SetupConstraints.Clock, Double) -> Void) throws {
        let value = try number(command, arguments) * timeUnit
        guard value >= 0 || command.name == "set_clock_latency" else { throw failure(command, "The value is negative.") }
        let names = try objects(command, arguments, queries: ["get_clocks"])
        for name in names {
            guard let index = constraints.clocks.firstIndex(where: { $0.name == name }) else { throw failure(command, "Clock \(name) does not exist.") }
            if !isEarliestOnly(arguments) { body(&constraints.clocks[index], value) }
        }
    }

    private func setDelay(_ command: SDCCommand, _ delays: inout [SetupConstraints.PortDelay], clocks: [SetupConstraints.Clock]) throws {
        let arguments = try arguments(command, flags: ["-max", "-min", "-rise", "-fall", "-add_delay", "-clock_fall"], options: ["-clock"])
        let value = try number(command, arguments) * timeUnit
        guard let word = arguments.values["-clock"] else {
            throw SetupAnalysisError.unsupportedConstraint(line: command.line, semantic: "a port delay without a clock")
        }
        let clock: String
        switch word {
        case .text(let name): clock = name
        case .objects:
            let found = try names(command, word, queries: ["get_clocks"])
            guard found.count == 1 else { throw failure(command, "A port delay needs one clock.") }
            clock = found[0]
        }
        guard clocks.contains(where: { $0.name == clock }) else { throw failure(command, "Clock \(clock) does not exist.") }
        let ports = try objects(command, arguments, queries: ["get_ports"])
        guard !isEarliestOnly(arguments) else { return }
        let edge: TimingEdge = arguments.flags.contains("-clock_fall") ? .fall : .rise
        for port in ports {
            if !arguments.flags.contains("-add_delay") { delays.removeAll { $0.port == port && ($0.clock != clock || $0.clockEdge != edge) } }
            let index: Int
            if let found = delays.firstIndex(where: { $0.port == port && $0.clock == clock && $0.clockEdge == edge }) { index = found } else {
                index = delays.count
                delays.append(.init(port: port, clock: clock, clockEdge: edge, delay: .init()))
            }
            for signal in edges(arguments) {
                let present = arguments.flags.contains("-add_delay") ? delays[index].delay[signal] : nil
                delays[index].delay[signal] = max(present ?? value, value)
            }
        }
    }

    private func setTransitions(_ command: SDCCommand, queries: Set<String>, _ transitions: inout [String: SetupConstraints.EdgeValues]) throws {
        let arguments = try arguments(command, flags: ["-max", "-min", "-rise", "-fall"])
        let value = try number(command, arguments) * timeUnit
        guard value >= 0 else { throw failure(command, "A transition is negative.") }
        let names = try objects(command, arguments, queries: queries)
        guard !isEarliestOnly(arguments) else { return }
        for name in names { for edge in edges(arguments) { transitions[name, default: .init()][edge] = value } }
    }

    // MARK: - Words

    private func arguments(_ command: SDCCommand, flags: Set<String> = [], options: Set<String> = []) throws -> Arguments {
        var result = Arguments()
        var index = 0
        while index < command.words.count {
            let word = command.words[index]
            index += 1
            guard case .text(let text) = word, text.hasPrefix("-"), Double(text) == nil else {
                result.positional.append(word)
                continue
            }
            if flags.contains(text) { result.flags.insert(text) }
            else if options.contains(text) {
                guard index < command.words.count, result.values[text] == nil else { throw failure(command, "Option \(text) has no single value.") }
                result.values[text] = command.words[index]
                index += 1
            } else { throw SetupAnalysisError.unsupportedConstraint(line: command.line, semantic: "\(command.name) \(text)") }
        }
        return result
    }

    private func isEarliestOnly(_ arguments: Arguments) -> Bool {
        (arguments.flags.contains("-min") && !arguments.flags.contains("-max"))
            || (arguments.flags.contains("-hold") && !arguments.flags.contains("-setup"))
    }

    private func edges(_ arguments: Arguments) -> [TimingEdge] {
        switch (arguments.flags.contains("-rise"), arguments.flags.contains("-fall")) {
        case (true, false): [.rise]
        case (false, true): [.fall]
        default: [.rise, .fall]
        }
    }

    private func numbers(_ word: SDCCommand.Word) -> [Double]? {
        guard case .text(let text) = word else { return nil }
        let values = text.split(whereSeparator: \.isWhitespace).map { Double($0) }
        guard values.allSatisfy({ $0?.isFinite == true }) else { return nil }
        return values.compactMap { $0 }
    }

    private func number(_ command: SDCCommand, _ arguments: Arguments) throws -> Double {
        guard arguments.positional.count == 2, let values = numbers(arguments.positional[0]), values.count == 1 else {
            throw failure(command, "Expected one number and the objects.")
        }
        return values[0]
    }

    private func objects(_ command: SDCCommand, _ arguments: Arguments, queries: Set<String>) throws -> [String] {
        try names(command, arguments.positional[1], queries: queries)
    }

    private func names(_ command: SDCCommand, _ word: SDCCommand.Word, queries: Set<String>) throws -> [String] {
        switch word {
        case .text(let text):
            let names = text.split(whereSeparator: \.isWhitespace).map(String.init)
            guard !names.isEmpty else { throw failure(command, "No object is named.") }
            return names
        case .objects(let query, let names):
            guard queries.contains(query), !names.contains(where: { $0.hasPrefix("-") }) else {
                throw SetupAnalysisError.unsupportedConstraint(line: command.line, semantic: "\(command.name) with query \(query)")
            }
            guard !names.isEmpty else { throw failure(command, "No object is named.") }
            return names
        }
    }

    private func failure(_ command: SDCCommand, _ message: String) -> SetupAnalysisError { .constraint(line: command.line, message: message) }
}
