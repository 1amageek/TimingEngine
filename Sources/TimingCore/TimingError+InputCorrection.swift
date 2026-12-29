extension TimingError {
    /// The correction of the one input-contract defect the error names, or `nil` when it names none.
    package var inputCorrection: String? {
        switch self {
        case .artifactReadFailed: "provide_a_readable_artifact"
        case .artifactDigestMismatch, .artifactSizeMismatch: "provide_the_artifact_matching_its_declared_identity"
        case .missingArtifact: "provide_the_missing_artifact"
        case .parseFailure: "correct_the_input_at_the_reported_line"
        case .invalidInput, .unsupportedSemantic, .spefOwnership, .parasiticReduction,
             .artifactWriteFailed, .invariantViolation: nil
        }
    }
}
