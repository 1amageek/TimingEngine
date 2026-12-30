import Testing
import TimingCore
@testable import SetupAnalysis

/// Compares the model of a cell with resistive wires with transistor simulations.
///
/// Both the values for plain capacitances and those for the wires come from ngspice with the models of SKY130
/// at 25 degrees, 1.8 V and the typical corner. The wires are spanning trees of placed nets.
struct WireLoadTests {
    struct Cell: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let edge: TimingEdge
        let delays: [Double]
        let transitions: [Double]
        /// Delay and transition at the driver for each of the wires.
        let expected: [(delay: Double, transition: Double)]
    }

    private static let capacitances: [Double] = [2, 5, 10, 20, 40, 80, 160, 320, 640, 1000, 1400]
    /// Lengths are 200, 809 and 1617 micrometers. Units are fF and ps.
    private static let loads: [(total: Double, far: Double, timeConstant: Double)] = [
        (42.4664, 23.0138, 4.20095), (141.4729, 71.7365, 69.98046), (350.7394, 245.0494, 97.74937),
    ]
    private static let thresholds = LibertyTimingView.Thresholds(input: 0.5, output: 0.5, slewLower: 0.2, slewUpper: 0.8, slewDerate: 1)

    static let cells: [Cell] = [
        .init(testDescription: "buf_1 rise", edge: .rise,
              delays: [58.71, 84.75, 127.19, 211.13, 378.31, 712.28, 1380.04, 2715.5, 5386.39, 8391.14, 11729.8],
              transitions: [30.09, 65.52, 124.98, 243.97, 482.01, 958.09, 1910.27, 3814.62, 7623.34, 11908.1, 16669.0],
              expected: [(397.03, 512.79), (1196.53, 1711.53), (2916.95, 4222.98)]),
        .init(testDescription: "buf_1 fall", edge: .fall,
              delays: [68.46, 81.51, 100.54, 137.12, 209.78, 354.97, 645.31, 1225.94, 2387.2, 3693.45, 5137.49],
              transitions: [16.45, 29.55, 51.88, 98.23, 192.62, 381.92, 760.58, 1517.92, 3032.61, 4736.64, 6630.01],
              expected: [(216.74, 204.99), (546.2, 682.53), (1276.74, 1684.19)]),
        .init(testDescription: "nor3_1 fall", edge: .fall,
              delays: [70.51, 95.18, 126.34, 172.95, 241.0, 354.49, 581.29, 1034.69, 1941.26, 2961.03, 4094.07],
              transitions: [58.34, 75.27, 96.0, 126.89, 180.13, 309.36, 600.29, 1190.27, 2370.18, 3697.51, 5172.28],
              expected: [(246.21, 187.8), (497.06, 534.96), (1061.08, 1321.74)]),
    ]

    private func interpolate(_ values: [Double], _ capacitance: Double) -> Double {
        let points = Self.capacitances
        let index = min(max((points.firstIndex { $0 > capacitance } ?? points.count) - 1, 0), points.count - 2)
        let part = (capacitance - points[index]) / (points[index + 1] - points[index])
        return values[index] + part * (values[index + 1] - values[index])
    }

    @Test(arguments: cells) func followsTransistors(cell: Cell) {
        for (wires, expected) in zip(Self.loads, cell.expected) {
            let first = wires.far * wires.timeConstant
            let load = WireLoad(total: wires.total, firstMoment: first, secondMoment: first * wires.timeConstant)
            let result = load.drive(Self.thresholds, edge: cell.edge) { interpolate(cell.delays, $0) } transition: { interpolate(cell.transitions, $0) }
            #expect(abs(result.delay / expected.delay - 1) < 0.045, "\(wires.total) fF: \(result.delay)")
            #expect(abs(result.transition / expected.transition - 1) < 0.055, "\(wires.total) fF: \(result.transition)")
        }
    }

    @Test func wiresWithoutResistanceLeaveTheTablesUnchanged() {
        let cell = Self.cells[0]
        let result = WireLoad(total: 100, firstMoment: 0, secondMoment: 0)
            .drive(Self.thresholds, edge: .rise) { interpolate(cell.delays, $0) } transition: { interpolate(cell.transitions, $0) }
        #expect(result.delay == interpolate(cell.delays, 100))
        #expect(result.transition == interpolate(cell.transitions, 100))
        // A resistance that hardly matters gives nearly the same.
        let near = WireLoad(total: 100, firstMoment: 50 * 1e-6, secondMoment: 50 * 1e-12)
            .drive(Self.thresholds, edge: .rise) { interpolate(cell.delays, $0) } transition: { interpolate(cell.transitions, $0) }
        #expect(abs(near.delay / result.delay - 1) < 1e-5)
        #expect(abs(near.transition / result.transition - 1) < 1e-5)
    }
}
