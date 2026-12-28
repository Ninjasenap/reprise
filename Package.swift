// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Reprise",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RepriseCore", targets: ["RepriseCore"]),
        .executable(name: "Reprise", targets: ["RepriseApp"]),
        .executable(name: "reprise-mcp", targets: ["RepriseMCP"]),
        .executable(name: "reprise-probe", targets: ["RepriseProbe"])
    ],
    targets: [
        .target(name: "RepriseCore"),
        .target(name: "RepriseMac", dependencies: ["RepriseCore"]),
        .executableTarget(name: "RepriseApp", dependencies: ["RepriseCore", "RepriseMac"]),
        .executableTarget(name: "RepriseMCP", dependencies: ["RepriseCore"]),
        .executableTarget(name: "RepriseProbe", dependencies: ["RepriseCore", "RepriseMac"]),
        .testTarget(name: "RepriseAppTests", dependencies: ["RepriseApp", "RepriseCore"]),
        .testTarget(name: "RepriseMacTests", dependencies: ["RepriseMac", "RepriseCore"]),
        .testTarget(name: "RepriseMCPTests", dependencies: ["RepriseMCP", "RepriseCore"]),
        .testTarget(name: "RepriseProbeTests", dependencies: ["RepriseProbe"]),
        .testTarget(name: "RepriseCoreTests", dependencies: ["RepriseCore"])
    ]
)
