// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Reprise",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RepriseCore", targets: ["RepriseCore"]),
        .executable(name: "reprise-probe", targets: ["RepriseProbe"])
    ],
    targets: [
        .target(name: "RepriseCore"),
        .executableTarget(name: "RepriseProbe", dependencies: ["RepriseCore"]),
        .testTarget(name: "RepriseCoreTests", dependencies: ["RepriseCore"])
    ]
)
