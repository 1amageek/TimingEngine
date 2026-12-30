import LogicIR
import TimingCore

/// The value of a function when only some of its inputs are known.
struct PartialValue: Equatable {
    /// The constant, or `nil` when an unknown input can change the value.
    var constant: Bool?
    /// Whether the observed input can move the value in the same or the opposite direction.
    var follows = false
    var opposes = false

    static func known(_ value: Bool) -> PartialValue { .init(constant: value) }
    static let unknown = PartialValue(constant: nil)
    static let observed = PartialValue(constant: nil, follows: true)

    var inverted: PartialValue { .init(constant: constant.map(!), follows: opposes, opposes: follows) }

    static func and(_ a: PartialValue, _ b: PartialValue) -> PartialValue {
        if a.constant == false || b.constant == false { return .known(false) }
        if a.constant == true { return b }
        if b.constant == true { return a }
        return .init(constant: nil, follows: a.follows || b.follows, opposes: a.opposes || b.opposes)
    }

    static func or(_ a: PartialValue, _ b: PartialValue) -> PartialValue { and(a.inverted, b.inverted).inverted }

    static func xor(_ a: PartialValue, _ b: PartialValue) -> PartialValue {
        if let value = a.constant { return value ? b.inverted : b }
        if let value = b.constant { return value ? a.inverted : a }
        let depends = a.follows || a.opposes || b.follows || b.opposes
        return .init(constant: nil, follows: depends, opposes: depends)
    }
}

extension LibertyBooleanFunctionFacts {
    /// Returns the value of the function for the given values of its symbols.
    func partialValue(_ value: (_ symbol: String) -> PartialValue) -> PartialValue {
        var nodes: [PartialValue] = []
        nodes.reserveCapacity(operations.count)
        for operation in operations {
            switch operation {
            case .constant(let constant): nodes.append(.known(constant))
            case .input(let slot): nodes.append(value(symbols[slot]))
            case .invert(let a): nodes.append(nodes[a.rawValue].inverted)
            case .and(let a, let b): nodes.append(.and(nodes[a.rawValue], nodes[b.rawValue]))
            case .or(let a, let b): nodes.append(.or(nodes[a.rawValue], nodes[b.rawValue]))
            case .xor(let a, let b): nodes.append(.xor(nodes[a.rawValue], nodes[b.rawValue]))
            }
        }
        return nodes[output.rawValue]
    }
}
