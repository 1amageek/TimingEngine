/// The setup slacks of a design for one set of wires.
public struct SetupReport: Sendable, Hashable {
    /// The rule that an endpoint must satisfy.
    public enum EndpointKind: String, Sendable, Hashable {
        case setup, recovery, latch, gatedClock, output
    }

    /// The worst slack at one pin or port.
    public struct Endpoint: Sendable, Hashable {
        /// `instance/pin` or the name of a port.
        public let name: String
        public let kind: EndpointKind
        /// Seconds. Negative when the data arrives too late.
        public let slack: Double
        public let launchClock: String
        public let captureClock: String
    }

    /// The constrained endpoints in the order of the netlist.
    public let endpoints: [Endpoint]
    /// Checked pins and output ports that no constrained path reaches, except constant ones.
    public let unconstrainedEndpoints: [String]
    /// The smallest slack of all paths through each net, or `nil` without a constrained path.
    public let netSlacks: [Double?]

    /// The smallest slack, or `nil` without a constrained endpoint.
    ///
    /// - Complexity: O(*n*) in the number of endpoints.
    public var worstSlack: Double? { endpoints.lazy.map(\.slack).min() }

    /// The sum of the negative slacks.
    ///
    /// - Complexity: O(*n*) in the number of endpoints.
    public var totalNegativeSlack: Double { endpoints.reduce(0) { $0 + min($1.slack, 0) } }
}
