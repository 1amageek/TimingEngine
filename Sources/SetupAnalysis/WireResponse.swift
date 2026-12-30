import Foundation
import TimingCore

/// The signal behind a wire that one pole describes and a linear ramp drives.
enum WireResponse {
    /// Returns the delay from the driver to the sink and the transition at the sink.
    ///
    /// - Parameters:
    ///   - slew: The transition at the driver as its library states it.
    ///   - timeConstant: The Elmore delay of the wire.
    ///   - driver: Thresholds of the library of the driver.
    ///   - sink: Thresholds of the library of the sink.
    static func evaluate(slew: Double, timeConstant: Double, edge: TimingEdge, driver: LibertyTimingView.Thresholds,
                         sink: LibertyTimingView.Thresholds) -> (delay: Double, slew: Double) {
        if timeConstant <= 0, driver == sink { return (0, slew) }
        let ramp = slew * driver.slewDerate / (driver.slewUpper - driver.slewLower)
        // Thresholds are levels. A falling signal has completed the part above the level.
        func completed(_ level: Double) -> Double { edge == .rise ? level : 1 - level }
        func time(_ level: Double) -> Double { reach(completed(level), ramp: ramp, timeConstant: timeConstant) }
        let delay = time(sink.input) - ramp * completed(driver.output)
        return (delay, abs(time(sink.slewUpper) - time(sink.slewLower)) / sink.slewDerate)
    }

    /// The time at which the response completes the fraction `part` of its change.
    static func reach(_ part: Double, ramp: Double, timeConstant: Double) -> Double {
        guard timeConstant > 0 else { return ramp * part }
        guard ramp > timeConstant * 1e-9 else { return -timeConstant * log(1 - part) }
        let remaining = timeConstant / ramp * -expm1(-ramp / timeConstant)
        if part >= 1 - remaining { return ramp + timeConstant * log(remaining / (1 - part)) }
        // The response is convex during the ramp, and this start lies behind the solution, so the steps approach it from above.
        var time = min(part * ramp + timeConstant, ramp)
        for _ in 0..<50 {
            let decay = exp(-time / timeConstant)
            let step = (time - timeConstant * (1 - decay) - part * ramp) / (1 - decay)
            time -= step
            if abs(step) <= 1e-12 * ramp { break }
        }
        return time
    }
}
