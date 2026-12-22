// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FitnessKit",
    platforms: [.iOS(.v26), .watchOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "DomainModels", targets: ["DomainModels"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
        .library(name: "Storage", targets: ["Storage"]),
    ],
    dependencies: [
        // SQLite toolkit: migrations, records, observation (MIT). Approved by the user for M1.
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1"),
    ],
    targets: [
        .target(name: "DomainModels"),
        .target(name: "DesignSystem"),
        .target(
            name: "Storage",
            dependencies: ["DomainModels", .product(name: "GRDB", package: "GRDB.swift")],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "DomainModelsTests", dependencies: ["DomainModels"]),
        .testTarget(name: "DesignSystemTests", dependencies: ["DesignSystem"]),
        .testTarget(name: "StorageTests", dependencies: ["Storage", "DomainModels"]),
    ]
)
