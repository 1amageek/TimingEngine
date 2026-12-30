import Foundation
import TimingCore

/// The load of a net as a capacitance at the driver and another behind a resistance.
///
/// The two capacitances and the resistance have the same first three moments of the current as the wires of the net.
struct WireLoad: Sendable {
    /// The capacitance of all wires and pins.
    private(set) var total = 0.0
    private(set) var far = 0.0
    /// The time constant of the resistance and the capacitance behind it.
    private(set) var timeConstant = 0.0

    init() {}

    /// Creates a load from sums over the terminals of a net.
    ///
    /// - Parameters:
    ///   - firstMoment: The sum of each capacitance times the Elmore delay to it.
    ///   - secondMoment: The sum of each capacitance times the second moment of the response at it.
    init(total: Double, firstMoment: Double, secondMoment: Double) {
        self.total = total
        guard firstMoment > 0, secondMoment > 0 else { return }
        far = min(firstMoment * firstMoment / secondMoment, total)
        timeConstant = secondMoment / firstMoment
    }

    /// Returns the delay and the transition of a cell that drives this load.
    ///
    /// The cell is a ramp behind a resistance. The resistance follows from the growth of the delay with the load,
    /// the duration of the ramp from the transition at the effective capacitance. That capacitance draws the same
    /// charge as this load until the output crosses the threshold of the delay.
    ///
    /// - Parameters:
    ///   - delay: The delay of the cell for a capacitance.
    ///   - transition: The transition of the cell for a capacitance, as its library states it.
    func drive(_ thresholds: LibertyTimingView.Thresholds, edge: TimingEdge, delay: (_ capacitance: Double) -> Double,
               transition: (_ capacitance: Double) -> Double) -> (delay: Double, transition: Double) {
        let lumped = delay(total)
        // Thresholds are levels. A falling signal has completed the part above the level.
        let low = edge == .rise ? thresholds.slewLower : 1 - thresholds.slewUpper
        let high = edge == .rise ? thresholds.slewUpper : 1 - thresholds.slewLower
        let middle = edge == .rise ? thresholds.output : 1 - thresholds.output
        guard far > 0 else { return (lumped, transition(total)) }
        let near = total - far
        // One pole would divide by this logarithm. A cell drives like a current source for most of its transition,
        // which leaves a smaller resistance for the end of it. The design document compares both with transistors.
        let resistance = (lumped - delay(near)) / far * -log(1 - middle)
        guard resistance > 0 else { return (lumped, transition(total)) }

        let step = log((1 - low) / (1 - high))
        var capacitance = total, stated = 0.0, source = resistance, ramp = 0.0
        var response = PiResponse(near: near, far: far, timeConstant: timeConstant, resistance: resistance, ramp: 0)
        // The capacitance falls from the total towards the solution.
        for _ in 0..<16 {
            stated = max(transition(capacitance), 0)
            let span = stated * thresholds.slewDerate, single = resistance * capacitance * step
            // A cell faster than its resistance permits has a smaller one and no ramp.
            source = single > span ? span / (capacitance * step) : resistance
            ramp = single > span ? 0 : (span * span - single * single).squareRoot() / (high - low)
            guard source > 0 else { return (delay(capacitance), stated) }
            response = PiResponse(near: near, far: far, timeConstant: timeConstant, resistance: source, ramp: ramp)
            let next = near + far * response.farValue(at: response.time(reaching: middle)) / middle
            let change = abs(capacitance - next)
            capacitance = next
            if change <= 1e-5 * total { break }
        }
        let single = source * capacitance
        let reference = WireResponse.reach(high, ramp: ramp, timeConstant: single) - WireResponse.reach(low, ramp: ramp, timeConstant: single)
        let span = response.time(reaching: high) - response.time(reaching: low)
        return (delay(capacitance), reference > 0 ? stated * span / reference : stated)
    }
}
