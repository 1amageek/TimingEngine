import TimingCore

/// Clocks and environment of a design, in seconds and farads.
public struct SetupConstraints: Sendable {
    /// One value for each signal edge.
    public struct EdgeValues: Sendable, Hashable {
        public var rise: Double?
        public var fall: Double?

        public init(rise: Double? = nil, fall: Double? = nil) {
            self.rise = rise
            self.fall = fall
        }

        subscript(edge: TimingEdge) -> Double? {
            get { edge == .rise ? rise : fall }
            set { if edge == .rise { rise = newValue } else { fall = newValue } }
        }
    }

    /// An ideal clock. Without a port it only times the environment.
    public struct Clock: Sendable, Hashable {
        public var name: String
        public var port: String?
        public var period: Double
        /// Times of the edges within the period.
        public var riseTime: Double
        public var fallTime: Double
        public var latency: Double
        public var uncertainty: Double
        /// The transition at the clock pins of registers.
        public var transition: Double

        public init(name: String, port: String?, period: Double, riseTime: Double, fallTime: Double,
                    latency: Double = 0, uncertainty: Double = 0, transition: Double = 0) {
            self.name = name
            self.port = port
            self.period = period
            self.riseTime = riseTime
            self.fallTime = fallTime
            self.latency = latency
            self.uncertainty = uncertainty
            self.transition = transition
        }
    }

    /// The largest delay between a port and a register outside the design.
    public struct PortDelay: Sendable, Hashable {
        public var port: String
        public var clock: String
        public var clockEdge: TimingEdge
        public var delay: EdgeValues

        public init(port: String, clock: String, clockEdge: TimingEdge = .rise, delay: EdgeValues) {
            self.port = port
            self.clock = clock
            self.clockEdge = clockEdge
            self.delay = delay
        }
    }

    /// The design that the source names.
    public var design: String?
    public var clocks: [Clock] = []
    public var inputDelays: [PortDelay] = []
    public var outputDelays: [PortDelay] = []
    /// Transitions of the signals at input ports. A port without a value has a transition of zero.
    public var inputTransitions: [String: EdgeValues] = [:]
    /// Transitions that replace the computed ones, by `instance/pin` of the driver or by port.
    public var assignedTransitions: [String: EdgeValues] = [:]
    /// Capacitances outside the output ports. A port without a value has none.
    public var loads: [String: Double] = [:]

    /// Creates constraints without clocks.
    public init() {}
}
