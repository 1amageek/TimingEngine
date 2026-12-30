/// The timing facts of selected cells that setup analysis evaluates.
///
/// Values are in seconds and farads. Every timing group of a selected cell is an arc, a check
/// or counted in ``Cell/omitted``.
public struct LibertyTimingView: Sendable {
    /// Fractions of the supply at which delays and transitions are measured, for one signal edge.
    public struct Thresholds: Sendable, Hashable {
        public let input: Double
        public let output: Double
        public let slewLower: Double
        public let slewUpper: Double
        /// The factor from the stated transition to the measured one.
        public let slewDerate: Double

        /// Creates thresholds from fractions between 0 and 1.
        public init(input: Double, output: Double, slewLower: Double, slewUpper: Double, slewDerate: Double) {
            self.input = input
            self.output = output
            self.slewLower = slewLower
            self.slewUpper = slewUpper
            self.slewDerate = slewDerate
        }
    }

    /// One pin or one bit of a bus.
    public struct Pin: Sendable {
        public let name: String
        public let direction: TimingPin.Direction
        public let riseCapacitance: Double
        public let fallCapacitance: Double
        /// The logic function of an output, when the source has one that can be read.
        public let function: LibertyBooleanFunctionFacts?
    }

    /// Delay and transition of the output for one of its edges.
    public struct Transfer: Sendable {
        public let delay: TimingLUT
        public let transition: TimingLUT
    }

    /// The condition that starts an arc.
    public enum Launch: Sendable, Hashable {
        /// Any change of the input. The sense relates the edges.
        case change(TimingSense)
        /// The given edge of the input, which starts both edges of the output.
        case edge(TimingEdge)
    }

    /// A path from an input to an output of the cell.
    public struct Arc: Sendable {
        public let from: Int
        public let to: Int
        public let launch: Launch
        public let condition: LibertyBooleanFunctionFacts?
        public let rise: Transfer?
        public let fall: Transfer?
        public let line: Int
    }

    /// The kinds of checks that limit the latest arrival.
    public enum CheckKind: String, Sendable, Hashable {
        case setup, recovery
    }

    /// The time for which an input must be stable before an edge of its related pin.
    public struct Check: Sendable {
        public let kind: CheckKind
        public let constrained: Int
        public let related: Int
        public let edge: TimingEdge
        public let condition: LibertyBooleanFunctionFacts?
        /// Tables over the transitions of the constrained and the related pin.
        public let rise: TimingLUT?
        public let fall: TimingLUT?
        public let line: Int
    }

    /// The facts of one cell.
    public struct Cell: Sendable {
        public let name: String
        public let pins: [Pin]
        public let arcs: [Arc]
        public let checks: [Check]
        public let isLatch: Bool
        /// The number of timing groups of each type that setup analysis does not use.
        public let omitted: [String: Int]
    }

    public let library: String
    public let timeUnit: Double
    public let capacitanceUnit: Double
    public let rise: Thresholds
    public let fall: Thresholds
    public let cells: [String: Cell]
}
