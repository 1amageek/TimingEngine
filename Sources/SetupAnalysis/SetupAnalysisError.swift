import Foundation

/// A fact of the input that setup analysis cannot evaluate.
public enum SetupAnalysisError: Error, LocalizedError, Sendable, Hashable {
    case constraint(line: Int, message: String)
    case unsupportedConstraint(line: Int, semantic: String)
    case undeclaredCell(instance: String, cell: String)
    case ambiguousCell(String)
    case unknownTerminal(net: String, terminal: String)
    case repeatedTerminal(net: String, terminal: String)
    case unsupportedDirection(pin: String)
    case severalDrivers(net: String)
    case combinationalLoop(pin: String)
    case unknownObject(String)
    case differentDesign(constraints: String, netlist: String)
    case clocksWithoutCommonPeriod(String, String)
    case tooManyClocks(count: Int, maximum: Int)
    case invalidWires(net: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .constraint(let line, let message): "Constraint at line \(line): \(message)"
        case .unsupportedConstraint(let line, let semantic): "Setup analysis does not evaluate the constraint at line \(line): \(semantic)"
        case .undeclaredCell(let instance, let cell): "No timing view declares cell \(cell) of instance \(instance)."
        case .ambiguousCell(let cell): "More than one timing view declares cell \(cell)."
        case .unknownTerminal(let net, let terminal): "Terminal \(terminal) of net \(net) does not exist."
        case .repeatedTerminal(let net, let terminal): "Terminal \(terminal) of net \(net) is connected already."
        case .unsupportedDirection(let pin): "The direction of pin \(pin) has no meaning for setup analysis."
        case .severalDrivers(let net): "Net \(net) has more than one driver."
        case .combinationalLoop(let pin): "Pin \(pin) lies on a combinational loop."
        case .unknownObject(let name): "The constraints name \(name), which the netlist does not have."
        case .differentDesign(let constraints, let netlist): "The constraints are for design \(constraints), not for \(netlist)."
        case .clocksWithoutCommonPeriod(let first, let second): "Clocks \(first) and \(second) have no common period within 1,000 cycles."
        case .tooManyClocks(let count, let maximum): "\(count) clocks exceed the maximum of \(maximum)."
        case .invalidWires(let net, let reason): "Wires of net \(net): \(reason)"
        }
    }
}
