// swift-tools-version: 6.4
import PackageDescription
let package = Package(name: "SetupAnalysisTool", platforms: [.macOS("27.0")], dependencies: [.package(name: "TimingEngine", path: "../../..")],
    targets: [.executableTarget(name: "SetupAnalysisTool", dependencies: [.product(name: "TimingCore", package: "TimingEngine"), .product(name: "SetupAnalysis", package: "TimingEngine")])])
