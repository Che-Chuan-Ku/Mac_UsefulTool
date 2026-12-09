// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AITaskMonitor",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AITaskMonitor", targets: ["AITaskMonitor"]),
        .executable(name: "aitm-hook", targets: ["aitm-hook"]),
    ],
    targets: [
        .target(name: "AITMCore"),
        .executableTarget(name: "aitm-hook", dependencies: ["AITMCore"]),
        .executableTarget(name: "AITaskMonitor", dependencies: ["AITMCore"]),
        .testTarget(name: "AITMCoreTests", dependencies: ["AITMCore"]),
    ],
    swiftLanguageModes: [.v5]
)
