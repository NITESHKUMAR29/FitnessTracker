// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FitnessKit",
    platforms: [.iOS(.v26), .watchOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "DomainModels", targets: ["DomainModels"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
        .library(name: "Catalog", targets: ["Catalog"]),
        .library(name: "SensorCapture", targets: ["SensorCapture"]),
        .library(name: "Storage", targets: ["Storage"]),
    ],
    dependencies: [
        // SQLite toolkit: migrations, records, observation (MIT). Approved by the user for M1.
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1"),
    ],
    targets: [
        .target(name: "DomainModels"),
        .target(name: "DesignSystem"),
        // Bundled exercise catalogue and routine templates. No GRDB, so the Watch can use it.
        .target(name: "Catalog", dependencies: ["DomainModels"], resources: [.process("Resources")]),
        // Platform-neutral sensor contracts: samples, chunk format, sampling stats, durable queue.
        .target(name: "SensorCapture", dependencies: ["DomainModels"]),
        .target(
            name: "Storage",
            dependencies: ["DomainModels", "Catalog", "SensorCapture", .product(name: "GRDB", package: "GRDB.swift")]
        ),
        .testTarget(name: "DomainModelsTests", dependencies: ["DomainModels"]),
        .testTarget(name: "DesignSystemTests", dependencies: ["DesignSystem"]),
        .testTarget(name: "StorageTests", dependencies: ["Storage", "DomainModels", "Catalog", "SensorCapture"]),
        .testTarget(name: "SensorCaptureTests", dependencies: ["SensorCapture", "DomainModels"]),
    ]
)
