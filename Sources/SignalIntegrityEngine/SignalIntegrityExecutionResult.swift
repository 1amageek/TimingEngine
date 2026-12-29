import CircuiteFoundation
import CircuiteFoundationCrypto
import Foundation
import TimingCore

/// Domain-owned signal-integrity result projected onto Foundation evidence.
public struct SignalIntegrityExecutionResult: Sendable, Hashable, Codable,
    ArtifactProducing, DiagnosticReporting, EvidenceProviding
{
    /// The result schema. It advances independently of the request schema.
    public static let currentSchemaVersion = SchemaVersion(major: 5, minor: 0, patch: 0)

    public let schemaVersion: SchemaVersion
    public let runID: String
    public let status: TimingExecutionStatus
    public let payload: SignalIntegrityPayload
    public let inputBindings: [TimingArtifactBinding]
    public let artifactBindings: [TimingArtifactBinding]
    public var artifacts: [ArtifactReference] { artifactBindings.map(\.reference) }
    public let diagnostics: [DesignDiagnostic]
    public let evidence: EvidenceManifest

    public init(
        runID: String,
        status: TimingExecutionStatus,
        payload: SignalIntegrityPayload,
        inputBindings: [TimingArtifactBinding] = [],
        artifactBindings: [TimingArtifactBinding] = [],
        diagnostics: [DesignDiagnostic] = [],
        provenance: ExecutionProvenance,
        schemaVersion: SchemaVersion = Self.currentSchemaVersion
    ) throws {
        guard schemaVersion == Self.currentSchemaVersion else {
            throw TimingError.invariantViolation(
                "Unsupported signal-integrity execution result schema version."
            )
        }
        guard provenance.inputs == inputBindings.map(\.reference) else {
            throw TimingError.invariantViolation(
                "Signal-integrity provenance inputs do not match the exact input bindings."
            )
        }
        if status == .completed {
            guard let configuration = payload.effectiveConfiguration,
                  configuration.modeIDs == payload.analyzedModes,
                  let process = payload.processID, !process.isEmpty,
                  let version = payload.pdkVersion, !version.isEmpty,
                  payload.violationCount == payload.violations.count,
                  payload.parasiticReduction?.policyID == configuration.reductionPolicyID else {
                throw TimingError.invariantViolation("Completed signal-integrity result lacks exact settings/process/coverage observations")
            }
        }
        self.schemaVersion = schemaVersion
        self.runID = runID
        self.status = status
        self.payload = payload
        self.inputBindings = inputBindings
        self.artifactBindings = artifactBindings
        self.diagnostics = diagnostics
        self.evidence = try EvidenceManifest.contentAddressed(
            provenance: provenance,
            artifacts: artifactBindings.map(\.reference),
            digester: SHA256ContentDigester()
        )
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let schemaVersion = try container.decode(SchemaVersion.self, forKey: .schemaVersion)
        let decodedEvidence = try container.decode(EvidenceManifest.self, forKey: .evidence)
        try self.init(
            runID: container.decode(String.self, forKey: .runID),
            status: container.decode(TimingExecutionStatus.self, forKey: .status),
            payload: container.decode(SignalIntegrityPayload.self, forKey: .payload),
            inputBindings: container.decode(
                [TimingArtifactBinding].self,
                forKey: .inputBindings
            ),
            artifactBindings: container.decode(
                [TimingArtifactBinding].self,
                forKey: .artifactBindings
            ),
            diagnostics: container.decode([DesignDiagnostic].self, forKey: .diagnostics),
            provenance: decodedEvidence.provenance,
            schemaVersion: schemaVersion
        )
        guard evidence == decodedEvidence else {
            throw DecodingError.dataCorruptedError(
                forKey: .evidence,
                in: container,
                debugDescription: "Signal-integrity evidence does not match the bound inputs, artifacts, or provenance."
            )
        }
    }
}
