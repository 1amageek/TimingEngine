import Foundation
import CircuiteFoundation
import LogicIR
import PDKCore
import TimingCore

public struct NativeSignalIntegrityEngine: SignalIntegrityExecuting {
    public static let capability = TimingCapability(
        engineID: "timing.signal-integrity",
        supportedInputFormats: [.json, .verilog, .sdc, .spef],
        supportedOutputFormats: [.json],
        features: ["foundation-request", "coupling-capacitance", "delta-delay", "noise-ratio", "provenance-digests", "artifact-persistence", "process-identity", "configuration-digest", "cancellation"],
        limitations: ["waveform-resolved-noise", "process-qualified-signoff", "equipotential-cap-load", "distributed-rc-dynamics-not-evaluated"]
    )

    public typealias Request = SignalIntegrityRequest
    public typealias Output = SignalIntegrityExecutionResult
    public let reader: any TimingArtifactReading
    public let artifactStore: (any TimingArtifactStoring)?
    public let parasiticParser: any TimingParasiticParsing
    public let constraintParser: any TimingConstraintParsing
    public let parasiticReducer: any TimingParasiticReducing
    public let designParser: any TimingDesignParsing

    public init(
        reader: (any TimingArtifactReading)? = nil,
        artifactStore: (any TimingArtifactStoring)? = nil,
        workspaceRoot: URL? = nil,
        parasiticParser: any TimingParasiticParsing = SPEFParser(),
        constraintParser: any TimingConstraintParsing = SDCParser(),
        parasiticReducer: any TimingParasiticReducing = EquipotentialTimingParasiticReducer(),
        designParser: any TimingDesignParsing = TimingDesignParser()
    ) {
        self.reader = reader ?? FileSystemTimingArtifactReader(workspaceRoot: workspaceRoot)
        self.artifactStore = artifactStore
        self.parasiticParser = parasiticParser
        self.constraintParser = constraintParser
        self.parasiticReducer = parasiticReducer
        self.designParser = designParser
    }

    public func execute(_ request: SignalIntegrityRequest) async throws -> SignalIntegrityExecutionResult {
        let startedAt = Date()
        do {
            try Task.checkCancellation()
            guard request.randomSeed == nil else {
                throw TimingError.unsupportedSemantic(format: "SI", semantic: "randomSeed in deterministic lumped analysis")
            }
            let design = try designParser.parse(try await reader.read(request.design), topDesignName: request.topDesignName)
            try Task.checkCancellation()
            guard design.topDesignName == request.topDesignName else { throw TimingError.invalidInput("SI top design does not match the retained design") }
            guard request.pdkManifest.descriptor.role == .input,
                  request.pdkManifest.descriptor.format == .json,
                  request.pdkManifest.digest.algorithm == .sha256 else {
                throw TimingError.invalidInput("SI requires an input-role SHA-256 JSON process manifest")
            }
            let manifestData = try await reader.read(request.pdkManifest)
            try Task.checkCancellation()
            let manifest: PDKManifest
            do { manifest = try PDKManifestCodec.decode(data: manifestData) }
            catch { throw TimingError.parseFailure(format: "PDK manifest", line: 1, message: error.localizedDescription) }
            guard manifest.validate().isValid, manifest.processID == request.processID, manifest.version == request.pdkVersion else {
                throw TimingError.invalidInput("SI process or PDK version/semantics does not match the retained manifest")
            }
            let constraintsData = try await reader.read(request.constraints)
            try Task.checkCancellation()
            let parasitics = try parasiticParser.parse(try await reader.read(request.parasitics))
            try Task.checkCancellation()
            let modeIDs = request.requestedModeIDs.isEmpty ? ["default"] : request.requestedModeIDs
            for modeID in modeIDs {
                try Task.checkCancellation()
                let constraints = try constraintParser.parse(constraintsData, modeID: modeID)
                let report = TimingCanonicalValidator().validateSignalIntegrity(design: design, constraints: constraints, parasitics: parasitics)
                guard report.isValid else {
                    throw TimingError.invalidInput("Canonical SI join failed: " + report.findings.map(\.code).sorted().joined(separator: ", "))
                }
            }
            let provenanceIssues = LogicDesignProvenanceValidation.issues(for: logicDesignReference(for: request))
            guard provenanceIssues.isEmpty else {
                return try provenanceBlockedEnvelope(
                    request: request,
                    startedAt: startedAt,
                    issues: provenanceIssues
                )
            }
            let reduced = try parasiticReducer.reduce(parasitics)
            try Task.checkCancellation()
            let configuration = try SignalIntegrityEffectiveConfiguration(modeIDs: modeIDs,
                maximumDeltaDelay: request.maxDeltaDelay, maximumNoiseRatio: request.maxNoiseRatio,
                reductionPolicyID: reduced.evidence.policyID)
            guard request.configurationDigest == nil || request.configurationDigest == configuration.digest else {
                throw TimingError.invalidInput("SI effective configuration digest mismatch")
            }
            var summaries: [SINetSummary] = []
            for coupling in reduced.couplings {
                try Task.checkCancellation()
                for victimNet in coupling.declaredVictims {
                    try Task.checkCancellation()
                    guard let victim = parasitics.network(named: victimNet), victim.resistanceInventory > 0 else {
                        throw TimingError.unsupportedSemantic(format: "SPEF", semantic: "coupling delta delay without victim resistance")
                    }
                    let ground = reduced.groundCapacitances[victimNet] ?? 0
                    let denominator = ground + coupling.capacitance
                    let noiseRatio = denominator == 0 ? 0 : coupling.capacitance / denominator
                    let deltaDelay = 0.69 * victim.resistanceInventory * coupling.capacitance
                    guard denominator.isFinite, noiseRatio.isFinite, deltaDelay.isFinite else {
                        throw TimingError.invalidInput("Signal-integrity numerical aggregate overflow.")
                    }
                    summaries.append(SINetSummary(victimNet: victimNet,
                        aggressorNet: coupling.firstNet == victimNet ? coupling.secondNet : coupling.firstNet,
                        couplingCapacitance: coupling.capacitance, noiseRatio: noiseRatio, deltaDelay: deltaDelay))
                }
            }
            let violations = summaries.filter {
                $0.deltaDelay > request.maxDeltaDelay || $0.noiseRatio > request.maxNoiseRatio
            }.map {
                SIViolation(
                    victimNet: $0.victimNet,
                    aggressorNet: $0.aggressorNet,
                    deltaDelay: $0.deltaDelay,
                    noiseRatio: $0.noiseRatio,
                    suggestedActions: ["reduce_coupling", "increase_victim_drive", "rerun_pex_with_coupling"]
                )
            }
            let provenance = TimingArtifactProvenance(
                designDigest: request.canonicalDesignDigest?.hexadecimalValue ?? request.design.digest.hexadecimalValue,
                libraryDigests: [],
                constraintDigest: request.constraints.digest.hexadecimalValue,
                pdkDigest: request.pdkDigest?.hexadecimalValue ?? request.pdkManifest.digest.hexadecimalValue,
                parasiticsDigest: request.parasitics.digest.hexadecimalValue
            )
            let payload = SignalIntegrityPayload(
                violationCount: violations.count,
                worstDeltaDelay: summaries.map(\.deltaDelay).max(),
                worstNoiseRatio: summaries.map(\.noiseRatio).max(),
                analyzedModes: modeIDs,
                analyzedNets: summaries,
                violations: violations,
                parasiticReduction: reduced.evidence,
                provenance: provenance,
                processID: manifest.processID, pdkVersion: manifest.version,
                effectiveConfiguration: configuration
            )
            var artifactBindings: [TimingArtifactBinding] = []
            try Task.checkCancellation()
            if let artifactStore {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let encoded = try encoder.encode(payload)
                try Task.checkCancellation()
                artifactBindings.append(try await artifactStore.store(
                    encoded,
                    artifactName: "timing-signal-integrity-report",
                    runID: request.runID,
                    kind: .report,
                    format: .json
                ))
            }
            let diagnostics = try violations.map { violation in
                DesignDiagnostic(
                    code: try DiagnosticCode(rawValue: "timing.signal_integrity.si_crosstalk_violation"),
                    severity: .error,
                    summary: "Crosstalk on \(violation.victimNet) from \(violation.aggressorNet) exceeds the configured limit.",
                    subject: .path(
                        try DesignPathReference(
                            facetID: DesignFacetID(rawValue: "timing"),
                            kindID: DesignEntityKindID(rawValue: "net"),
                            localIdentifier: violation.victimNet
                        )
                    ),
                    suggestedActions: violation.suggestedActions.map { SuggestedAction(code: $0, summary: $0) }
                )
            } + reduced.evidence.diagnostics(prefix: "timing.signal_integrity")
            return try SignalIntegrityExecutionResult(
                runID: request.runID,
                status: .completed,
                payload: payload,
                inputBindings: request.artifactBindings,
                artifactBindings: artifactBindings,
                diagnostics: diagnostics,
                provenance: try makeProvenance(startedAt: startedAt, completedAt: Date(), inputs: request.inputs),
                schemaVersion: SignalIntegrityRequest.currentSchemaVersion
            )
        } catch is CancellationError {
            return try SignalIntegrityExecutionResult(runID: request.runID, status: .cancelled,
                payload: .init(violationCount: 0, worstDeltaDelay: nil), inputBindings: request.artifactBindings,
                diagnostics: [.init(severity: .error, code: "timing.signal_integrity.cancelled", message: "Signal-integrity analysis was cancelled")],
                provenance: makeProvenance(startedAt: startedAt, completedAt: Date(), inputs: request.inputs))
        } catch let error as TimingError {
            if case .artifactWriteFailed = error {
                return try failedEnvelope(request: request, startedAt: startedAt, error: error)
            }
            return try blockedEnvelope(request: request, startedAt: startedAt, error: error)
        } catch {
            return try SignalIntegrityExecutionResult(
                runID: request.runID,
                status: .failed,
                payload: SignalIntegrityPayload(violationCount: 0, worstDeltaDelay: nil),
                inputBindings: request.artifactBindings,
                diagnostics: [DesignDiagnostic(
                    severity: .error,
                    code: "timing.signal_integrity.execution_failed",
                    message: error.localizedDescription,
                    suggestedActions: ["inspect_input_artifacts", "reproduce_with_timing_cli"]
                )],
                provenance: try makeProvenance(startedAt: startedAt, completedAt: Date(), inputs: request.inputs),
                schemaVersion: SignalIntegrityRequest.currentSchemaVersion
            )
        }
    }

    private func blockedEnvelope(
        request: SignalIntegrityRequest,
        startedAt: Date,
        error: TimingError
    ) throws -> SignalIntegrityExecutionResult {
        try SignalIntegrityExecutionResult(
            runID: request.runID,
            status: .blocked,
            payload: SignalIntegrityPayload(violationCount: 0, worstDeltaDelay: nil),
            inputBindings: request.artifactBindings,
            diagnostics: [DesignDiagnostic(
                severity: .error,
                code: code(for: error),
                message: error.localizedDescription,
                suggestedActions: ["inspect_input_artifacts", "check_spef_coupling_data"]
            )],
            provenance: try makeProvenance(startedAt: startedAt, completedAt: Date(), inputs: request.inputs),
            schemaVersion: SignalIntegrityRequest.currentSchemaVersion
        )
    }

    private func provenanceBlockedEnvelope(
        request: SignalIntegrityRequest,
        startedAt: Date,
        issues: [LogicDesignProvenanceValidation.Issue]
    ) throws -> SignalIntegrityExecutionResult {
        try SignalIntegrityExecutionResult(
            runID: request.runID,
            status: .blocked,
            payload: SignalIntegrityPayload(violationCount: 0, worstDeltaDelay: nil),
            inputBindings: request.artifactBindings,
            diagnostics: issues.map { issue in
                DesignDiagnostic(
                    severity: .error,
                    code: issue.diagnosticCode,
                    message: issue.message,
                    suggestedActions: ["repair_design_provenance", "recreate_design_handoff"]
                )
            },
            provenance: try makeProvenance(startedAt: startedAt, completedAt: Date(), inputs: request.inputs),
            schemaVersion: SignalIntegrityRequest.currentSchemaVersion
        )
    }

    private func failedEnvelope(
        request: SignalIntegrityRequest,
        startedAt: Date,
        error: TimingError
    ) throws -> SignalIntegrityExecutionResult {
        try SignalIntegrityExecutionResult(
            runID: request.runID,
            status: .failed,
            payload: SignalIntegrityPayload(violationCount: 0, worstDeltaDelay: nil),
            inputBindings: request.artifactBindings,
            diagnostics: [DesignDiagnostic(
                severity: .error,
                code: "timing.signal_integrity.artifact_write_failed",
                message: error.localizedDescription,
                suggestedActions: ["inspect_output_directory", "retry_with_writable_artifact_store"]
            )],
            provenance: try makeProvenance(startedAt: startedAt, completedAt: Date(), inputs: request.inputs),
            schemaVersion: SignalIntegrityRequest.currentSchemaVersion
        )
    }

    private func code(for error: TimingError) -> String {
        switch error {
        case .parseFailure, .spefOwnership, .parasiticReduction: return "timing.signal_integrity.parse_failed"
        case .missingArtifact: return "timing.signal_integrity.missing_artifact"
        case .artifactReadFailed: return "timing.signal_integrity.artifact_read_failed"
        case .artifactDigestMismatch: return "timing.signal_integrity.artifact_digest_mismatch"
        case .artifactSizeMismatch: return "timing.signal_integrity.artifact_size_mismatch"
        case .unsupportedSemantic: return "timing.signal_integrity.unsupported_semantic"
        case .invalidInput: return "timing.signal_integrity.invalid_input"
        case .artifactWriteFailed: return "timing.signal_integrity.artifact_write_failed"
        case .invariantViolation: return "timing.signal_integrity.invariant_violation"
        }
    }

    private func makeProvenance(
        startedAt: Date,
        completedAt: Date,
        inputs: [ArtifactReference]
    ) throws -> ExecutionProvenance {
        try ExecutionProvenance(
            producer: ProducerIdentity(
                kind: .engine,
                identifier: "timing.signal-integrity",
                version: "3.0.0",
                build: TimingRuntimeIdentity.currentExecutableDigest()
            ),
            inputs: inputs,
            invocation: ExecutionInvocation.inProcess(
                entryPoint: "SignalIntegrityEngine.NativeSignalIntegrityEngine.execute"
            ),
            environment: try TimingRuntimeIdentity.environmentFingerprint(
                toolchain: "timing.signal-integrity-3.0.0"
            ),
            startedAt: startedAt,
            completedAt: completedAt
        )
    }
    private func logicDesignReference(for request: SignalIntegrityRequest) -> LogicDesignReference {
        LogicDesignReference(
            artifact: request.design.reference,
            topDesignName: request.topDesignName,
            designDigest: request.canonicalDesignDigest?.hexadecimalValue ?? request.design.digest.hexadecimalValue,
            provenance: LogicDesignProvenance(
                sourceDesignDigest: request.canonicalDesignDigest?.hexadecimalValue ?? request.design.digest.hexadecimalValue,
                inputDesignDigest: request.design.digest.hexadecimalValue,
                producerID: "timing.signal-integrity",
                producerVersion: "3.0.0",
                runID: request.runID
            )
        )
    }
}
