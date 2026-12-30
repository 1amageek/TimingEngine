import Foundation

/// The voltages of a load of two capacitances that a ramp behind a resistance drives, as fractions of the full change.
struct PiResponse {
    private let ramp: Double
    private let poles: (slow: Double, fast: Double)
    /// The part of the slow pole in the voltage at the driver and at the far capacitance. The fast pole has the rest.
    private let near: Double
    private let far: Double

    /// Creates a response.
    ///
    /// - Parameters:
    ///   - timeConstant: The time constant of the far capacitance and the resistance before it.
    ///   - resistance: The resistance of the source.
    ///   - ramp: The duration of the ramp.
    init(near: Double, far: Double, timeConstant: Double, resistance: Double, ramp: Double) {
        self.ramp = ramp
        // The denominator is 1 + linear * s + square * s^2 and has two real roots.
        let square = resistance * near * timeConstant, linear = resistance * (near + far) + timeConstant
        let root = max(linear * linear - 4 * square, 0).squareRoot()
        poles = (2 / (linear + root), square > 0 ? (linear + root) / (2 * square) : .infinity)
        let share = root > 0 ? (linear + root) / (2 * root) : 1
        self.far = share
        self.near = share * (1 - timeConstant * poles.slow)
    }

    /// The voltage at the far capacitance.
    func farValue(at time: Double) -> Double { value(at: time, share: far).value }

    /// The time at which the voltage at the driver completes the fraction `part`.
    func time(reaching part: Double) -> Double {
        var low = 0.0, high = ramp + 1 / poles.slow
        while value(at: high, share: near).value < part { low = high; high *= 2 }
        var time = (low + high) / 2
        // Steps that leave the interval are replaced by its middle, so the search ends.
        for _ in 0..<60 {
            let current = value(at: time, share: near)
            if current.value < part { low = time } else { high = time }
            let next = time + (part - current.value) / current.slope
            let step = (next > low && next < high ? next : (low + high) / 2) - time
            time += step
            if abs(step) <= 1e-9 * high { break }
        }
        return time
    }

    /// The voltage and its slope for the given part of the slow pole.
    private func value(at time: Double, share: Double) -> (value: Double, slope: Double) {
        let slow = Self.term(time, ramp, poles.slow), fast = Self.term(time, ramp, poles.fast)
        return (1 - share * slow.rest - (1 - share) * fast.rest, share * slow.slope + (1 - share) * fast.slope)
    }

    /// What one pole has not completed yet, and the negative slope of that.
    private static func term(_ time: Double, _ ramp: Double, _ pole: Double) -> (rest: Double, slope: Double) {
        guard pole < .infinity else { return time < ramp ? (1 - time / ramp, 1 / ramp) : (0, 0) }
        guard ramp * pole > 1e-9 else {
            let decay = exp(-pole * time)
            return (decay, pole * decay)
        }
        if time < ramp {
            let completed = -expm1(-pole * time)
            return (1 - (time - completed / pole) / ramp, completed / ramp)
        }
        let rest = exp(-pole * (time - ramp)) * -expm1(-pole * ramp) / (pole * ramp)
        return (rest, pole * rest)
    }
}
