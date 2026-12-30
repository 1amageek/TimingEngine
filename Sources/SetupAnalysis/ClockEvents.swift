import TimingCore

/// The edges of all clocks. Edge 2*i* is the rising and 2*i* + 1 the falling one of clock *i*.
struct ClockEvents: Sendable {
    /// A set of clock edges as bits.
    typealias Mask = UInt64
    static let maximumClockCount = 32

    let clocks: [SetupConstraints.Clock]
    /// The smallest positive time from a launching to a capturing edge.
    private var separations: [Double] = []

    var count: Int { clocks.count * 2 }

    init(_ clocks: [SetupConstraints.Clock]) throws {
        self.clocks = clocks
        guard clocks.count <= Self.maximumClockCount else {
            throw SetupAnalysisError.tooManyClocks(count: clocks.count, maximum: Self.maximumClockCount)
        }
        // Femtoseconds make the common period exact.
        func ticks(_ clock: SetupConstraints.Clock, _ time: Double) throws -> Int {
            let value = (time * 1e15).rounded()
            guard value.isFinite, abs(value) < 1e17 else { throw SetupAnalysisError.unknownObject("time of clock \(clock.name)") }
            return Int(value)
        }
        let periods = try clocks.map { clock in
            let period = try ticks(clock, clock.period)
            guard period > 0 else { throw SetupAnalysisError.unknownObject("period of clock \(clock.name)") }
            return period
        }
        let times = try clocks.flatMap { [try ticks($0, $0.riseTime), try ticks($0, $0.fallTime)] }
        for launch in times.indices {
            for capture in times.indices {
                let a = periods[launch / 2], b = periods[capture / 2]
                var divisor = a, rest = b
                while rest != 0 { (divisor, rest) = (rest, divisor % rest) }
                guard a / divisor <= 1_000, b / divisor <= 1_000 else {
                    throw SetupAnalysisError.clocksWithoutCommonPeriod(clocks[launch / 2].name, clocks[capture / 2].name)
                }
                // The distances of all edges of the two clocks differ by multiples of the common divisor of the periods.
                let distance = ((times[capture] - times[launch]) % divisor + divisor) % divisor
                separations.append(Double(distance == 0 ? divisor : distance) * 1e-15)
            }
        }
    }

    func separation(from launch: Int, to capture: Int) -> Double { separations[launch * count + capture] }
    func latency(_ event: Int) -> Double { clocks[event / 2].latency }

    static func event(clock: Int, edge: TimingEdge) -> Int { clock * 2 + (edge == .rise ? 0 : 1) }

    /// Calls `body` with each edge in `mask`.
    static func forEach(_ mask: Mask, _ body: (Int) -> Void) {
        var mask = mask
        while mask != 0 {
            body(mask.trailingZeroBitCount)
            mask &= mask - 1
        }
    }
}
