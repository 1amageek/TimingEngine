extension LibertySourceError {
    /// The correction of the one malformed-source defect the error locates, or `nil` when it locates none.
    package var inputCorrection: String? {
        switch self {
        case .syntax: "correct_the_input_at_the_reported_line"
        case .invalidUTF8: "correct_the_encoding_at_the_reported_byte"
        case .resource, .invalidLimit, .invalidCapacity, .arithmeticOverflow, .unsupportedSemantics,
             .nestingLimit, .conversion: nil
        }
    }
}
