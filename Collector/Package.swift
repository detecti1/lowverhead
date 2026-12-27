// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Collector",
    platforms: [.macOS(.v12)],
    products: [
        .library(name: "Collector", type: .static, targets: ["Collector"]),
        .library(name: "CollectorClient", type: .static, targets: ["CollectorClient"]),
        .executable(name: "LowverheadCollector", targets: ["LowverheadCollector"])
    ],
    targets: [
        .target(name: "Collector"),
        .target(name: "CollectorProtocol", dependencies: ["Collector"]),
        .target(name: "CollectorClient", dependencies: ["CollectorProtocol"]),
        .executableTarget(name: "LowverheadCollector", dependencies: ["CollectorProtocol"]),
        .testTarget(name: "CollectorTests", dependencies: ["Collector", "CollectorClient", "LowverheadCollector"])
    ]
)
