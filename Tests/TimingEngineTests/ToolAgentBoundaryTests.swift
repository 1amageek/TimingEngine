import CircuiteFoundation
import CircuiteFoundationCrypto
import Foundation
import STAEngine
import SignalIntegrityEngine
import Testing
import TimingCore
import TimingEngine

@Suite("Tool and agent boundary", .timeLimit(.minutes(1)))
struct ToolAgentBoundaryTests {
    @Test("setup and hold violations report facts and no proposal", arguments: [STAAnalysisKind.setup, .hold])
    func timingViolationReportsFactsOnly(_ kind: STAAnalysisKind) async throws {
        let delay = kind == .setup ? "20ns" : "-5ns"
        let (request, reader) = try Self.fixture(inputDelay: delay)
        let result = try await NativeSTAEngine(reader: reader).execute(request)
        #expect(result.status == .completed)
        let violation = try #require(result.payload.violations.first { $0.kind == kind }, "\(result.payload)")
        #expect(violation.slack < 0 && violation.modeID == "functional" && violation.cornerID == "typical")
        let diagnostic = try #require(result.diagnostics.first { $0.code.rawValue == "timing.sta.\(kind.rawValue)_violation" })
        for fact in [violation.endpoint, "functional", "typical"] { #expect(diagnostic.summary.contains(fact)) }
        #expect(result.diagnostics.allSatisfy { $0.suggestedActions.isEmpty }, "\(result.diagnostics)")
        let encoded = try JSONEncoder().encode(result)
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let payload = try #require(object["payload"] as? [String: Any])
        let violations = try #require(payload["violations"] as? [[String: Any]])
        #expect(payload["repairCandidates"] == nil && payload["endpoints"] != nil)
        #expect(!violations.isEmpty && violations.allSatisfy { $0["suggestedActions"] == nil && $0["slack"] != nil })
        #expect(try JSONDecoder().decode(STAExecutionResult.self, from: encoded) == result)
    }

    @Test("crosstalk violations report measured values and applied limits only")
    func crosstalkViolationReportsFactsOnly() async throws {
        let (request, reader) = try SignalIntegritySemanticTests.fixture()
        let result = try await NativeSignalIntegrityEngine(reader: reader).execute(request)
        let violation = try #require(result.payload.violations.first)
        let diagnostic = try #require(result.diagnostics.first {
            $0.code.rawValue == "timing.signal_integrity.si_crosstalk_violation"
        })
        for fact in [violation.victimNet, violation.aggressorNet, "\(violation.deltaDelay)", "\(violation.noiseRatio)",
                     "limit \(request.maxDeltaDelay)", "limit \(request.maxNoiseRatio)"] {
            #expect(diagnostic.summary.contains(fact), "\(diagnostic.summary)")
        }
        #expect(result.diagnostics.allSatisfy { $0.suggestedActions.isEmpty }, "\(result.diagnostics)")
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(result)) as? [String: Any])
        let payload = try #require(object["payload"] as? [String: Any])
        let violations = try #require(payload["violations"] as? [[String: Any]])
        #expect(!violations.isEmpty && violations.allSatisfy { $0["suggestedActions"] == nil })
    }

    @Test("input-contract errors name exactly their correction", arguments: [
        ("library", "timing.sta.sta_unsupported_semantic", "correct_the_input_at_the_reported_line"),
        ("unreadable", "timing.sta.artifact_read_failed", "provide_a_readable_artifact")
    ])
    func inputErrorsNameTheirCorrection(scenario: String, code: String, action: String) async throws {
        let (request, reader) = try Self.fixture(inputDelay: "1ns", library: scenario == "library" ? "library (broken) {" : TimingCoreTests.liberty)
        let result = scenario == "unreadable"
            ? try await NativeSTAEngine().execute(request)
            : try await NativeSTAEngine(reader: reader).execute(request)
        #expect(result.status == .blocked)
        #expect(result.diagnostics.map(\.code.rawValue) == [code], "\(result.diagnostics)")
        #expect(result.diagnostics.flatMap(\.suggestedActions).map(\.code) == [action])
    }

    @Test("results from the earlier schema are rejected")
    func earlierResultSchemaIsRejected() async throws {
        let (request, reader) = try Self.fixture(inputDelay: "1ns")
        let result = try await NativeSTAEngine(reader: reader).execute(request)
        #expect(result.schemaVersion == SchemaVersion(major: 5, minor: 0, patch: 0))
        #expect(STARequest.currentSchemaVersion == SchemaVersion(major: 4, minor: 0, patch: 0))
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(result)) as? [String: Any])
        object["schemaVersion"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(STARequest.currentSchemaVersion))
        let earlier = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(STAExecutionResult.self, from: earlier) }
    }

    @Test("capabilities list computed features only")
    func capabilitiesListComputedFeaturesOnly() {
        let features = TimingEngineService.nativeCapabilities.flatMap(\.features)
        #expect(features.contains("mmmc-setup-hold"))
        #expect(!features.contains { $0.contains("repair") || $0.contains("approval") || $0.contains("review") })
    }

    private static func fixture(inputDelay: String, library: String = TimingCoreTests.liberty) throws -> (STARequest, InMemoryTimingArtifactReader) {
        let design = TimingDesign(topDesignName: "top",
            ports: [.init(name: "clk", direction: .input), .init(name: "in", direction: .input), .init(name: "q", direction: .output)],
            instances: [.init(name: "U1", cell: "INV", connections: ["A": "in", "Y": "n1"]),
                        .init(name: "FF1", cell: "DFF", connections: ["D": "n1", "CLK": "clk", "Q": "q"])],
            nets: [.init(name: "n1")])
        let constraints = """
        create_clock -name clk -period 10ns [get_ports clk]
        set_input_delay \(inputDelay) -clock clk [get_ports in]
        set_output_delay 2ns -clock clk [get_ports q]
        """
        let data = [try JSONEncoder().encode(design), Data(library.utf8), Data(constraints.utf8),
                    try STATestProcessFactory.data(library: Data(library.utf8))]
        let formats: [ArtifactFormat] = [.json, .liberty, .sdc, .json]
        let bindings = try data.enumerated().map { index, bytes in
            let reference = try ArtifactReference(digest: SHA256ContentDigester().digest(data: bytes), byteCount: UInt64(bytes.count),
                descriptor: .init(role: .input, kind: .netlist, format: formats[index]))
            return try TimingArtifactBinding(reference: reference, availability: .local(artifactID: reference.id,
                rootID: .init(rawValue: TimingArtifactBinding.workspaceRootIdentifier), relativePath: .init(segments: ["input-\(index)"])))
        }
        let request = try STARequest(runID: "boundary", design: bindings[0], topDesignName: "top",
            libraries: [TimingLibraryReference(artifact: bindings[1], cornerIDs: ["typical"])], constraints: bindings[2],
            requestedModeIDs: ["functional"], requestedCornerIDs: ["typical"], pdkManifest: bindings[3], processID: "test", pdkVersion: "1")
        return (request, InMemoryTimingArtifactReader(artifacts: Dictionary(uniqueKeysWithValues: zip(bindings.map(\.id), data))))
    }
}
