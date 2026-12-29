import CircuiteFoundation
import CircuiteFoundationCrypto
import CircuiteFoundationFileSystem
import CircuiteFoundationFoundation
import Foundation
import SignalIntegrityEngine
import STAEngine
import Testing
import TimingCore

@Suite("Timing CLI processes")
struct TimingCLIProcessTests {
    @Test("STA CLI retains exact process/corner selection in its real persisted report")
    func staCLIRetainsProcessSelection() async throws {
        let fixture = try STAProcessCLIFixture()
        defer { fixture.remove() }
        let result = try runExecutable(named: "timingengine", arguments: fixture.arguments)
        #expect(result.exitCode == 0)
        let execution = try JSONDecoder().decode(STAExecutionResult.self, from: Data(result.standardOutput.utf8))
        #expect(execution.status == .completed)
        #expect(execution.payload.analyzedCorners == ["typical"])
        #expect(abs(try #require(execution.payload.worstSetupSlack) - 6e-9) < 1e-20)
        let selection = try #require(execution.payload.processSelection)
        #expect(selection.processID == "test")
        #expect(selection.pdkVersion == "1")
        #expect(selection.corners.map(\.cornerID) == ["typical"])
        let report = try #require(execution.artifactBindings.first)
        let bytes = try await FileSystemTimingArtifactReader(workspaceRoot: fixture.root).read(report)
        #expect(try JSONDecoder().decode(STAPayload.self, from: bytes) == execution.payload)
        #expect(execution.inputBindings.contains { $0.reference == selection.manifest })
        #expect(execution.inputBindings.contains { $0.reference == selection.librariesByCorner["typical"] })
    }

    @Test("STA CLI rejects missing identities and unknown or mismatched corners", arguments: [
        "missing-corner", "missing-process", "missing-version", "unknown-corner", "wrong-process", "wrong-version"
    ])
    func staCLIRejectsProcessSelection(_ failure: String) throws {
        let fixture = try STAProcessCLIFixture()
        defer { fixture.remove() }
        var arguments = fixture.arguments
        let option: String
        switch failure {
        case "missing-corner", "unknown-corner": option = "--corner"
        case "missing-process", "wrong-process": option = "--process"
        default: option = "--pdk-version"
        }
        let index = try #require(arguments.firstIndex(of: option))
        if failure.hasPrefix("missing-") { arguments.removeSubrange(index...index + 1) }
        else { arguments[index + 1] = "absent" }
        let result = try runExecutable(named: "timingengine", arguments: arguments)
        #expect(result.exitCode != 0)
        #expect(!FileManager.default.fileExists(atPath: fixture.root.appending(path: "out").path))
        if !failure.hasPrefix("missing-") {
            let execution = try JSONDecoder().decode(STAExecutionResult.self, from: Data(result.standardOutput.utf8))
            #expect(execution.status == .blocked)
            #expect(execution.artifactBindings.isEmpty)
            #expect(execution.payload.processSelection == nil)
            #expect(execution.diagnostics.first?.code.rawValue == "timing.sta.invalid_input")
        } else {
            #expect(result.standardOutput.contains(option))
        }
    }

    @Test("timing CLI invalid invocation exits nonzero")
    func timingCLIInvalidInvocationExitsNonzero() throws {
        let result = try runExecutable(named: "timingengine", arguments: [])

        #expect(result.exitCode != 0)
        #expect(result.standardOutput.contains("error"))
    }

    @Test("OpenSTA adapter invalid invocation exits nonzero")
    func openSTAAdapterInvalidInvocationExitsNonzero() throws {
        let result = try runExecutable(named: "opensta-oracle-adapter", arguments: [])

        #expect(result.exitCode != 0)
        #expect(result.standardOutput.contains("failed"))
    }

    @Test("OpenSTA adapter records the resolved executable SHA-256")
    func openSTAAdapterRecordsExecutableDigest() async throws {
        let fixture = try OpenSTAProcessFixture(
            toolBody: """
            printf '%s\n' 'TIMINGENGINE_SETUP_BEGIN'
            printf '%s\n' '  1.000e-01   slack (MET)'
            printf '%s\n' 'TIMINGENGINE_SETUP_END'
            printf '%s\n' 'TIMINGENGINE_HOLD_BEGIN'
            printf '%s\n' ' -5.000e-02   slack (VIOLATED)'
            printf '%s\n' 'TIMINGENGINE_HOLD_END'
            """
        )
        defer { fixture.remove() }

        let result = try runExecutable(
            named: "opensta-oracle-adapter",
            arguments: fixture.arguments(version: "3.1.0")
        )

        #expect(result.exitCode == 0)
        let execution = try JSONDecoder().decode(
            STAExecutionResult.self,
            from: Data(result.standardOutput.utf8)
        )
        let executableDigest = try SHA256ContentDigester().digest(
            fileAt: fixture.executable,
            using: .sha256
        )
        #expect(execution.status == .completed)
        #expect(abs(try #require(execution.payload.worstSetupSlack) - 1e-10) < 1e-24)
        #expect(abs(try #require(execution.payload.worstHoldSlack) + 5e-11) < 1e-24)
        #expect(execution.evidence.provenance.supportingTools.count == 1)
        #expect(execution.evidence.provenance.supportingTools[0].build == executableDigest.hexadecimalValue)
        let invocationExecutable = try #require(
            execution.evidence.provenance.invocation?.executable
        )
        #expect(invocationExecutable != fixture.executable.path(percentEncoded: false))
        #expect(invocationExecutable.hasPrefix(
            fixture.root.appending(path: ".timingengine/runs/opensta-process-fixture/opensta").path
        ))
        let standardOutput = try #require(execution.artifactBindings.first {
            $0.materializationDescription.contains("stdout.log")
        })
        let standardError = try #require(execution.artifactBindings.first {
            $0.materializationDescription.contains("stderr.log")
        })
        let reader = FileSystemTimingArtifactReader(workspaceRoot: fixture.root)
        let standardOutputData = try await reader.read(standardOutput)
        _ = try await reader.read(standardError)
        #expect(String(decoding: standardOutputData, as: UTF8.self)
            .contains("TIMINGENGINE_SETUP_BEGIN"))
    }

    @Test("OpenSTA adapter rejects a declared version not reported by the executable")
    func openSTAAdapterRejectsVersionMismatch() throws {
        let fixture = try OpenSTAProcessFixture(toolBody: "exit 0")
        defer { fixture.remove() }

        let result = try runExecutable(
            named: "opensta-oracle-adapter",
            arguments: fixture.arguments(version: "9.9.9")
        )

        #expect(result.exitCode != 0)
        let execution = try JSONDecoder().decode(
            STAExecutionResult.self,
            from: Data(result.standardOutput.utf8)
        )
        #expect(execution.status == .failed)
        #expect(execution.diagnostics.map(\.code.rawValue) == ["OPENSTA_VERSION_MISMATCH"])
        #expect(execution.diagnostics.allSatisfy { $0.suggestedActions.isEmpty })
    }

    @Test("OpenSTA adapter rejects a non-executable file")
    func openSTAAdapterRejectsNonExecutableFile() throws {
        let fixture = try OpenSTAProcessFixture(toolBody: "exit 0")
        defer { fixture.remove() }
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o644],
            ofItemAtPath: fixture.executable.path(percentEncoded: false)
        )

        let result = try runExecutable(
            named: "opensta-oracle-adapter",
            arguments: fixture.arguments(version: "3.1.0")
        )

        #expect(result.exitCode != 0)
        let execution = try JSONDecoder().decode(
            STAExecutionResult.self,
            from: Data(result.standardOutput.utf8)
        )
        #expect(execution.status == .failed)
        #expect(execution.diagnostics.map(\.code.rawValue) == ["OPENSTA_EXECUTABLE_NOT_EXECUTABLE"])
        #expect(execution.diagnostics.flatMap(\.suggestedActions).map(\.code) == ["provide_an_executable_opensta_path"])
    }

    @Test("OpenSTA adapter rejects executable mutation during analysis")
    func openSTAAdapterRejectsExecutableMutation() throws {
        let fixture = try OpenSTAProcessFixture(
            toolBody: """
            chmod u+w "$0"
            printf '%s\n' '# mutated during analysis' >> "$0"
            printf '%s\n' 'TIMINGENGINE_SETUP_BEGIN'
            printf '%s\n' ' 0.100   slack (MET)'
            printf '%s\n' 'TIMINGENGINE_SETUP_END'
            printf '%s\n' 'TIMINGENGINE_HOLD_BEGIN'
            printf '%s\n' ' 0.050   slack (MET)'
            printf '%s\n' 'TIMINGENGINE_HOLD_END'
            """
        )
        defer { fixture.remove() }

        let result = try runExecutable(
            named: "opensta-oracle-adapter",
            arguments: fixture.arguments(version: "3.1.0")
        )

        #expect(result.exitCode != 0)
        let execution = try JSONDecoder().decode(
            STAExecutionResult.self,
            from: Data(result.standardOutput.utf8)
        )
        #expect(execution.status == .failed)
        #expect(execution.diagnostics.map(\.code.rawValue) == ["OPENSTA_EXECUTABLE_MUTATED"])
        #expect(execution.artifactBindings.contains {
            $0.materializationDescription.contains("stdout.log")
        })
        #expect(execution.artifactBindings.contains {
            $0.materializationDescription.contains("stderr.log")
        })
    }

    @Test("OpenSTA adapter rejects run identifiers that are not stable path identities")
    func openSTAAdapterRejectsInvalidRunIdentifier() throws {
        let fixture = try OpenSTAProcessFixture(toolBody: "exit 0")
        defer { fixture.remove() }
        var arguments = fixture.arguments(version: "3.1.0")
        let runIDIndex = try #require(arguments.firstIndex(of: "--run-id")).advanced(by: 1)
        arguments[runIDIndex] = "../colliding-run"

        let result = try runExecutable(
            named: "opensta-oracle-adapter",
            arguments: arguments
        )

        #expect(result.exitCode != 0)
        let execution = try JSONDecoder().decode(
            STAExecutionResult.self,
            from: Data(result.standardOutput.utf8)
        )
        #expect(execution.status == .failed)
        #expect(execution.diagnostics.map(\.code.rawValue) == ["OPENSTA_ADAPTER_INPUT_INVALID"])
        #expect(!FileManager.default.fileExists(
            atPath: fixture.root.appending(path: ".timingengine/runs/__colliding-run").path
        ))
    }

    @Test("Actual OpenSTA version-probe timeout retains original cause and binary streams")
    func openSTAVersionProbeFailureRetainsRawBytes() throws {
        let fixture = try OpenSTAProcessFixture(toolBody: "exit 0")
        defer { fixture.remove() }
        try Data("#!/bin/sh\nprintf '\\377'; printf '\\376' >&2; exec sleep 5\n".utf8).write(to: fixture.executable)
        var args = fixture.arguments(version: "3.1.0")
        let index = try #require(args.firstIndex(of: "--timeout")) + 1
        args[index] = "0.15"
        let observed = try runExecutable(named: "opensta-oracle-adapter", arguments: args)
        #expect(observed.exitCode != 0)
        let output = Data(observed.standardOutput.utf8)
        try retainCLIExecution(root: fixture.root, output: output, caseID: "version-probe-raw-failure")
        let result = try JSONDecoder().decode(STAExecutionResult.self, from: output)
        #expect(result.status == .failed)
        let timeout = try #require(result.diagnostics.first { $0.code.rawValue == "OPENSTA_TIMED_OUT" })
        #expect(timeout.suggestedActions.map(\.code) == ["--timeout"])
        #expect(timeout.summary.hasSuffix("Applied --timeout limit: 0.15 s."))
        let object = try #require(JSONSerialization.jsonObject(with: output) as? [String: Any])
        let failure = try #require(object["processFailure"] as? [String: String])
        #expect(failure["cause"] == "OPENSTA_TIMED_OUT")
        #expect(Data(base64Encoded: try #require(failure["standardOutputBase64"])) == Data([0xff]))
        #expect(Data(base64Encoded: try #require(failure["standardErrorBase64"])) == Data([0xfe]))
    }

    @Test("SI direct CLI retains real numerical/settings observations and refuses semantic mismatches", arguments: ["success", "wrong-process", "wrong-config", "seed"])
    func siCLIExactSemanticExecution(_ scenario: String) async throws {
        let fixture = try STAProcessCLIFixture()
        defer { fixture.remove() }
        try JSONEncoder().encode(SignalIntegritySemanticTests.design).write(to: fixture.root.appending(path: "design.json"))
        try Data(SignalIntegritySemanticTests.constraints.utf8).write(to: fixture.root.appending(path: "constraints.sdc"))
        try Data(SignalIntegritySemanticTests.spef.utf8).write(to: fixture.root.appending(path: "parasitics.spef"))
        var arguments = ["run-si", "--workspace-root", fixture.root.path, "--design", fixture.root.appending(path: "design.json").path,
            "--constraints", fixture.root.appending(path: "constraints.sdc").path, "--pdk-manifest", fixture.root.appending(path: "pdk.json").path,
            "--spef", fixture.root.appending(path: "parasitics.spef").path, "--top", "top", "--process", scenario == "wrong-process" ? "other" : "test",
            "--pdk-version", "1", "--mode", "functional", "--max-delta-delay", "1e-12", "--max-noise-ratio", "0.5",
            "--out", fixture.root.appending(path: "si-out").path]
        if scenario == "wrong-config" { arguments += ["--expected-configuration-digest", String(repeating: "0", count: 64)] }
        if scenario == "seed" { arguments += ["--random-seed", "1"] }
        let observed = try runExecutable(named: "timingengine", arguments: arguments)
        let bytes = Data(observed.standardOutput.utf8)
        try retainCLIExecution(root: fixture.root, output: bytes, caseID: "si-" + scenario)
        let result = try JSONDecoder().decode(SignalIntegrityExecutionResult.self, from: bytes)
        if scenario == "success" {
            #expect(observed.exitCode == 0)
            #expect(result.status == .completed)
            #expect(result.payload.violationCount == 1)
            #expect(abs(try #require(result.payload.worstDeltaDelay) - 1.38e-12) < 1e-25)
            #expect(abs(try #require(result.payload.worstNoiseRatio) - 2.0 / 3) < 1e-15)
            #expect(result.payload.effectiveConfiguration?.algorithmIdentity == "timing.signal-integrity.3.0.0")
            #expect(result.payload.processID == "test")
            let report = try #require(result.artifactBindings.first)
            let retained = try await FileSystemTimingArtifactReader(workspaceRoot: fixture.root).read(report)
            #expect(try JSONDecoder().decode(SignalIntegrityPayload.self, from: retained) == result.payload)
            #expect(result.inputBindings.count == 4)
        } else {
            #expect(observed.exitCode != 0)
            #expect(result.status == .blocked)
            #expect(result.artifactBindings.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: fixture.root.appending(path: "si-out").path))
        }
    }

    private func retainCLIExecution(root: URL, output: Data, caseID: String) throws {
        guard let base = ProcessInfo.processInfo.environment["TIMING_CLI_EVIDENCE_ROOT"] else { return }
        let directory = URL(filePath: base).appending(path: caseID + "-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: root, to: directory)
        try output.write(to: directory.appending(path: "execution-result.json"), options: .withoutOverwriting)
        print("retained timing CLI evidence: " + directory.path)
    }

    func runExecutable(
        named name: String,
        arguments: [String]
    ) throws -> (exitCode: Int32, standardOutput: String) {
        let process = Process()
        process.executableURL = try executableURL(named: name)
        process.arguments = arguments
        let standardOutput = Pipe()
        process.standardOutput = standardOutput
        process.standardError = FileHandle.nullDevice
        try process.run()
        let bytes = standardOutput.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: bytes, as: UTF8.self))
    }

    private func executableURL(named name: String) throws -> URL {
        let fileManager = FileManager.default
        let environment = ProcessInfo.processInfo.environment
        var candidates: [URL] = []
        if let productsDirectory = environment["BUILT_PRODUCTS_DIR"] {
            candidates.append(URL(fileURLWithPath: productsDirectory).appending(path: name))
        }
        // The test resource bundle anchors the products directory without relying
        // on another test having loaded it before process lookup.
        var resourceAncestor = Bundle.module.bundleURL
        for _ in 0..<6 {
            resourceAncestor.deleteLastPathComponent()
            candidates.append(resourceAncestor.appending(path: name))
        }
        var processAncestor = URL(fileURLWithPath: CommandLine.arguments[0])
        for _ in 0..<8 {
            processAncestor.deleteLastPathComponent()
            candidates.append(processAncestor.appending(path: name))
        }
        var ancestor = Bundle.main.bundleURL
        for _ in 0..<6 {
            ancestor.deleteLastPathComponent()
            candidates.append(ancestor.appending(path: name))
        }
        for bundle in Bundle.allBundles + Bundle.allFrameworks {
            var bundleAncestor = bundle.bundleURL
            for _ in 0..<6 {
                bundleAncestor.deleteLastPathComponent()
                candidates.append(bundleAncestor.appending(path: name))
            }
        }
        guard let executable = candidates.first(where: {
            fileManager.isExecutableFile(atPath: $0.path(percentEncoded: false))
        }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return executable
    }
}

private struct OpenSTAProcessFixture {
    let root: URL
    let executable: URL
    let design: URL
    let library: URL
    let constraints: URL
    let pdkManifest: URL

    init(toolBody: String, replacementBody: String? = nil) throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "OpenSTAProcessFixture-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        executable = root.appending(path: "opensta")
        design = root.appending(path: "design.v")
        library = root.appending(path: "cells.lib")
        constraints = root.appending(path: "constraints.sdc")
        pdkManifest = root.appending(path: "pdk.json")

        let tool = """
        #!/bin/sh
        if [ "$1" = "-version" ]; then
          printf '%s\n' 'OpenSTA 3.1.0'
          exit 0
        fi
        \(toolBody)
        """
        try Data(tool.utf8).write(to: executable, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: executable.path(percentEncoded: false)
        )
        if let replacementBody {
            let replacement = URL(filePath: executable.path(percentEncoded: false) + ".replacement")
            try Data("#!/bin/sh\n\(replacementBody)\n".utf8).write(to: replacement, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: replacement.path(percentEncoded: false)
            )
        }
        try Data("module top(); endmodule\n".utf8).write(to: design, options: .atomic)
        try Data("library(test) { time_unit : \"1ns\"; }\n".utf8).write(to: library, options: .atomic)
        try Data("create_clock -period 1 clk\n".utf8).write(to: constraints, options: .atomic)
        try Data("{}\n".utf8).write(to: pdkManifest, options: .atomic)
    }

    func arguments(version: String) -> [String] {
        [
            "--run-id", "opensta-process-fixture",
            "--oracle-id", "opensta",
            "--oracle-version", version,
            "--sta", executable.path(percentEncoded: false),
            "--design", design.path(percentEncoded: false),
            "--library", library.path(percentEncoded: false),
            "--constraints", constraints.path(percentEncoded: false),
            "--pdk-manifest", pdkManifest.path(percentEncoded: false),
            "--top", "top",
            "--workspace-root", root.path(percentEncoded: false),
            "--timeout", "5", "--maximum-output-bytes", "65536", "--cleanup-timeout", "5"
        ]
    }

    func remove() {
        do {
            try FileManager.default.removeItem(at: root)
        } catch {
            Issue.record(error)
        }
    }
}
