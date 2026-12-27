// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Collector",
    platforms: [.macOS(.v12)],
    products: [.library(name: "Collector", type: .static, targets: ["Collector"])],
    targets: [
        .target(name: "Collector"),
        .testTarget(name: "CollectorTests", dependencies: ["Collector"])
    ]
)
