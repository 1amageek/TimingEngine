import Foundation
import TimingCore

public struct SignalIntegrityPayload: Sendable, Hashable, Codable {
    public var violationCount: Int
    public var worstDeltaDelay: Double?
    public var worstNoiseRatio: Double?
    public var analyzedModes: [String]
    public var analyzedNets: [SINetSummary]
    public var violations: [SIViolation]
    public var parasiticReduction: TimingParasiticReductionEvidence?
    public var provenance: TimingArtifactProvenance
    public var processID: String?
    public var pdkVersion: String?
    public var effectiveConfiguration: SignalIntegrityEffectiveConfiguration?

    public init(
        violationCount: Int,
        worstDeltaDelay: Double?,
        worstNoiseRatio: Double? = nil,
        analyzedModes: [String] = [],
        analyzedNets: [SINetSummary] = [],
        violations: [SIViolation] = [],
        parasiticReduction: TimingParasiticReductionEvidence? = nil,
        provenance: TimingArtifactProvenance = TimingArtifactProvenance(),
        processID: String? = nil, pdkVersion: String? = nil,
        effectiveConfiguration: SignalIntegrityEffectiveConfiguration? = nil
    ) {
        self.violationCount = violationCount
        self.worstDeltaDelay = worstDeltaDelay
        self.worstNoiseRatio = worstNoiseRatio
        self.analyzedModes = analyzedModes
        self.analyzedNets = analyzedNets
        self.violations = violations
        self.parasiticReduction = parasiticReduction
        self.provenance = provenance
        self.processID = processID; self.pdkVersion = pdkVersion
        self.effectiveConfiguration = effectiveConfiguration
    }

    private enum CodingKeys: String, CodingKey {
        case violationCount
        case worstDeltaDelay
        case worstNoiseRatio
        case analyzedModes
        case analyzedNets
        case violations
        case parasiticReduction
        case provenance, processID, pdkVersion, effectiveConfiguration
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            violationCount: try container.decode(Int.self, forKey: .violationCount),
            worstDeltaDelay: try container.decodeIfPresent(Double.self, forKey: .worstDeltaDelay),
            worstNoiseRatio: try container.decodeIfPresent(Double.self, forKey: .worstNoiseRatio),
            analyzedModes: try container.decode([String].self, forKey: .analyzedModes),
            analyzedNets: try container.decode([SINetSummary].self, forKey: .analyzedNets),
            violations: try container.decode([SIViolation].self, forKey: .violations),
            parasiticReduction: try container.decodeIfPresent(TimingParasiticReductionEvidence.self, forKey: .parasiticReduction),
            provenance: try container.decode(TimingArtifactProvenance.self, forKey: .provenance),
            processID: try container.decodeIfPresent(String.self, forKey: .processID),
            pdkVersion: try container.decodeIfPresent(String.self, forKey: .pdkVersion),
            effectiveConfiguration: try container.decodeIfPresent(SignalIntegrityEffectiveConfiguration.self, forKey: .effectiveConfiguration)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(violationCount, forKey: .violationCount)
        try container.encodeIfPresent(worstDeltaDelay, forKey: .worstDeltaDelay)
        try container.encodeIfPresent(worstNoiseRatio, forKey: .worstNoiseRatio)
        try container.encode(analyzedModes, forKey: .analyzedModes)
        try container.encode(analyzedNets, forKey: .analyzedNets)
        try container.encode(violations, forKey: .violations)
        try container.encodeIfPresent(parasiticReduction, forKey: .parasiticReduction)
        try container.encode(provenance, forKey: .provenance)
        try container.encodeIfPresent(processID, forKey: .processID)
        try container.encodeIfPresent(pdkVersion, forKey: .pdkVersion)
        try container.encodeIfPresent(effectiveConfiguration, forKey: .effectiveConfiguration)
    }
}
