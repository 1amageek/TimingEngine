import CircuiteFoundation
import CircuiteFoundationCrypto
import Foundation
import SignalIntegrityEngine
import Testing
import TimingCore

@Suite(.timeLimit(.minutes(1)))
struct SignalIntegritySemanticTests {
    static var design: TimingDesign {
        .init(topDesignName: "top", ports: [.init(name: "clk", direction: .input)], instances: [],
            nets: [.init(name: "victim"), .init(name: "aggressor")])
    }
    static let constraints = "create_clock -name clk -period 10ns [get_ports clk]"
    static let spef = """
    *SPEF "IEEE 1481-1998"
    *CAP_UNIT 1 PF
    *RES_UNIT 1 OHM
    *D_NET victim 0.03
    *CAP
    1 victim 0.01
    2 victim aggressor 0.02
    *RES
    1 victim aggressor 100
    *END
    """
    static func fixture(failure: String? = nil, expectedConfiguration: ContentDigest? = nil) throws -> (SignalIntegrityRequest, InMemoryTimingArtifactReader) {
        var design = Self.design
        if failure == "unknown-net" { design.nets.removeLast() }
        let designData = failure == "malformed-design" ? Data("{}".utf8) : try JSONEncoder().encode(design)
        let manifest = try TimingTestResources.corpusRoot.appending(path: "fixtures/simple/pdk.json")
        let pdkData = failure == "malformed-manifest" ? Data("{}".utf8) : try Data(contentsOf: manifest)
        let sdc = failure == "unknown-port" ? "create_clock -name clk -period 10ns [get_ports absent]" : Self.constraints
        let data = [designData, Data(sdc.utf8), pdkData, Data(Self.spef.utf8)]
        let bindings = try data.enumerated().map { index, bytes in
            let formats: [ArtifactFormat] = [.json, .sdc, .json, .spef]
            let value = try ArtifactReference(digest: SHA256ContentDigester().digest(data: bytes), byteCount: UInt64(bytes.count),
                descriptor: .init(role: .input, kind: .netlist, format: formats[index]))
            return try TimingArtifactBinding(reference: value, availability: .local(artifactID: value.id,
                rootID: .init(rawValue: TimingArtifactBinding.workspaceRootIdentifier), relativePath: .init(segments: ["input-\(index)"])))
        }
        let request = try SignalIntegrityRequest(runID: "si-semantic", design: bindings[0],
            topDesignName: failure == "wrong-top" ? "other" : "top", constraints: bindings[1],
            requestedModeIDs: ["functional"], pdkManifest: bindings[2],
            processID: failure == "wrong-process" ? "other" : "fixture-process",
            pdkVersion: failure == "wrong-version" ? "2" : "1", parasitics: bindings[3],
            maxDeltaDelay: 1e-12, maxNoiseRatio: 0.5,
            configurationDigest: failure == "wrong-config" ? .init(algorithm: .sha256, hexadecimalValue: String(repeating: "0", count: 64)) : expectedConfiguration,
            randomSeed: failure == "seed" ? 1 : nil)
        return (request, InMemoryTimingArtifactReader(artifacts: Dictionary(uniqueKeysWithValues: zip(bindings.map(\.id), data))))
    }
    @Test func exactInputsProduceAnalyticalLumpedNumbers() async throws {
        let (request, reader) = try Self.fixture()
        let result = try await NativeSignalIntegrityEngine(reader: reader).execute(request)
        #expect(result.status == .completed)
        #expect(abs(try #require(result.payload.worstDeltaDelay) - 1.38e-12) < 1e-25)
        #expect(abs(try #require(result.payload.worstNoiseRatio) - 2.0 / 3) < 1e-15)
        #expect(result.payload.violationCount == 1)
    }
    @Test(arguments: ["malformed-design", "malformed-manifest", "wrong-top", "wrong-process", "wrong-version", "unknown-net", "unknown-port", "wrong-config", "seed"])
    func semanticMismatchCannotComplete(_ failure: String) async throws {
        let (request, reader) = try Self.fixture(failure: failure)
        let result = try await NativeSignalIntegrityEngine(reader: reader).execute(request)
        #expect(result.status == .blocked)
        #expect(result.artifactBindings.isEmpty)
    }
    @Test func observedConfigurationCanBeReplayed() async throws {
        let (request, reader) = try Self.fixture()
        let first = try await NativeSignalIntegrityEngine(reader: reader).execute(request)
        let configuration = try #require(first.payload.effectiveConfiguration)
        let (replay, replayReader) = try Self.fixture(expectedConfiguration: configuration.digest)
        let second = try await NativeSignalIntegrityEngine(reader: replayReader).execute(replay)
        #expect(second.status == .completed)
        #expect(second.payload.effectiveConfiguration == configuration)
        #expect(second.payload.analyzedNets == first.payload.analyzedNets)
        #expect(first.payload.processID == "fixture-process")
        #expect(first.payload.pdkVersion == "1")
    }
    @Test(arguments: ["missing-settings", "contradictory-modes", "changed-threshold", "old-schema"])
    func completedReaderRejectsMissingOrContradictoryObservations(_ failure: String) async throws {
        let (request, reader) = try Self.fixture()
        let result = try await NativeSignalIntegrityEngine(reader: reader).execute(request)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(result)) as? [String: Any])
        var payload = try #require(object["payload"] as? [String: Any])
        switch failure {
        case "missing-settings": payload.removeValue(forKey: "effectiveConfiguration")
        case "contradictory-modes": payload["analyzedModes"] = ["other"]
        case "changed-threshold":
            var settings = try #require(payload["effectiveConfiguration"] as? [String: Any])
            settings["maximumDeltaDelay"] = 2e-12
            payload["effectiveConfiguration"] = settings
        default: object["schemaVersion"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SchemaVersion(major: 3, minor: 0, patch: 0)))
        }
        object["payload"] = payload
        let bytes = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(SignalIntegrityExecutionResult.self, from: bytes) }
    }
    @Test func completedEnvelopeRequiresReductionBeforeAndAfterPersistence() async throws {
        let (request, reader) = try Self.fixture()
        let result = try await NativeSignalIntegrityEngine(reader: reader).execute(request)
        try #require(result.status == .completed)
        var payload = result.payload
        try #require(payload.parasiticReduction != nil)
        payload.parasiticReduction = nil
        let reason = "Completed signal-integrity result lacks exact settings/process/coverage observations"
        do {
            _ = try SignalIntegrityExecutionResult(
                runID: result.runID, status: .completed, payload: payload,
                inputBindings: result.inputBindings, artifactBindings: result.artifactBindings,
                diagnostics: result.diagnostics, provenance: result.evidence.provenance)
            Issue.record("Accepted completed SI without reduction evidence.")
        } catch TimingError.invariantViolation(let message) {
            #expect(message == reason)
        }
        let encoded = try JSONEncoder().encode(result)
        let original = try JSONDecoder().decode(SignalIntegrityExecutionResult.self, from: encoded)
        #expect(original == result)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var wire = try #require(object["payload"] as? [String: Any])
        try #require(wire.removeValue(forKey: "parasiticReduction") != nil)
        object["payload"] = wire
        let changed = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        do {
            _ = try JSONDecoder().decode(SignalIntegrityExecutionResult.self, from: changed)
            Issue.record("Decoded completed SI without reduction evidence.")
        } catch TimingError.invariantViolation(let message) {
            #expect(message == reason)
        }
    }

    @Test func preCancelledTaskCannotPublish() async throws {
        let (request, reader) = try Self.fixture()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await NativeSignalIntegrityEngine(reader: reader, artifactStore: UnexpectedSIStore()).execute(request)
        }
        let result = try await task.value
        #expect(result.status == .cancelled)
        #expect(result.artifactBindings.isEmpty)
    }
    @Test func readerCancellationRemainsCancelled() async throws {
        let (request, _) = try Self.fixture()
        let result = try await NativeSignalIntegrityEngine(reader: CancellingSIReader()).execute(request)
        #expect(result.status == .cancelled)
        #expect(result.artifactBindings.isEmpty)
    }
}

private struct CancellingSIReader: TimingArtifactReading {
    func read(_ artifact: TimingArtifactBinding) async throws -> Data { throw CancellationError() }
}

private struct UnexpectedSIStore: TimingArtifactStoring {
    func store(_ data: Data, artifactName: String?, runID: String, kind: ArtifactKind,
               format: ArtifactFormat) async throws -> TimingArtifactBinding {
        Issue.record("Cancelled SI execution reached report publication")
        throw TimingError.invariantViolation("Unexpected report publication")
    }
}
