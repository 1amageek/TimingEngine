import CircuiteFoundation
import CircuiteFoundationCrypto
import Foundation
import TimingCore

/// Actual deterministic lumped SI settings; caller expectations are not observations.
public struct SignalIntegrityEffectiveConfiguration: Sendable, Hashable, Codable {
    public let algorithmIdentity: String
    public let reductionPolicyID: String
    public let modeIDs: [String]
    public let maximumDeltaDelay: Double
    public let maximumNoiseRatio: Double
    public let digest: ContentDigest

    public init(modeIDs: [String], maximumDeltaDelay: Double, maximumNoiseRatio: Double,
                reductionPolicyID: String) throws {
        guard !modeIDs.isEmpty, Set(modeIDs).count == modeIDs.count,
              modeIDs.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              maximumDeltaDelay.isFinite, maximumDeltaDelay >= 0,
              maximumNoiseRatio.isFinite, maximumNoiseRatio >= 0,
              reductionPolicyID == TimingParasiticReductionEvidence.currentPolicyID else {
            throw TimingError.invalidInput("Invalid effective signal-integrity configuration")
        }
        algorithmIdentity = "timing.signal-integrity.3.0.0"
        self.reductionPolicyID = reductionPolicyID; self.modeIDs = modeIDs
        self.maximumDeltaDelay = maximumDeltaDelay; self.maximumNoiseRatio = maximumNoiseRatio
        var bytes = Data()
        func frame(_ text: String) {
            bytes.append(contentsOf: String(text.utf8.count).utf8); bytes.append(58); bytes.append(contentsOf: text.utf8)
        }
        frame("timing.signal-integrity.configuration.v1"); frame(algorithmIdentity); frame(reductionPolicyID)
        frame(String(modeIDs.count)); modeIDs.forEach(frame)
        frame(String(maximumDeltaDelay.bitPattern)); frame(String(maximumNoiseRatio.bitPattern))
        digest = try SHA256ContentDigester().digest(data: bytes)
    }
    private enum CodingKeys: String, CodingKey {
        case algorithmIdentity, reductionPolicyID, modeIDs, maximumDeltaDelay, maximumNoiseRatio, digest
    }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(modeIDs: c.decode([String].self, forKey: .modeIDs),
            maximumDeltaDelay: c.decode(Double.self, forKey: .maximumDeltaDelay),
            maximumNoiseRatio: c.decode(Double.self, forKey: .maximumNoiseRatio),
            reductionPolicyID: c.decode(String.self, forKey: .reductionPolicyID))
        guard algorithmIdentity == (try c.decode(String.self, forKey: .algorithmIdentity)),
              digest == (try c.decode(ContentDigest.self, forKey: .digest)) else {
            throw DecodingError.dataCorruptedError(forKey: .digest, in: c, debugDescription: "Signal-integrity effective configuration changed")
        }
    }
}
