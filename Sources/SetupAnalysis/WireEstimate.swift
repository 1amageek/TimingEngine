/// The resistance and capacitance of the wires of each net.
public struct WireEstimate: Sendable {
    /// A wire between two terminals of a net. Half of its capacitance lies at each end.
    public struct Segment: Sendable, Hashable {
        /// Positions in the terminals of the net.
        public var from: Int
        public var to: Int
        /// Ohms.
        public var resistance: Double
        /// Farads.
        public var capacitance: Double

        public init(from: Int, to: Int, resistance: Double, capacitance: Double) {
            self.from = from
            self.to = to
            self.resistance = resistance
            self.capacitance = capacitance
        }
    }

    private(set) var segments: [Segment] = []
    private(set) var starts: [Int] = [0]

    /// Creates an estimate without nets.
    public init() {}

    /// The number of nets whose wires are stated.
    public var netCount: Int { starts.count - 1 }

    /// Reserves space for `netCount` nets with `segmentCount` segments in total.
    public mutating func reserveCapacity(netCount: Int, segmentCount: Int) {
        starts.reserveCapacity(netCount + 1)
        segments.reserveCapacity(segmentCount)
    }

    /// Adds the wires of the next net in the order of the netlist. They form a tree over its terminals.
    public mutating func appendNet(_ wires: some Sequence<Segment>) {
        segments.append(contentsOf: wires)
        starts.append(segments.count)
    }

    func segments(of net: Int) -> ArraySlice<Segment> { segments[starts[net]..<starts[net + 1]] }
}
