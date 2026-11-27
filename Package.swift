// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AverageHuman",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "AverageHuman", targets: ["AverageHuman"]),
        .executable(name: "averagehuman-mcp", targets: ["AverageHumanMCP"]),
        .library(name: "AverageHumanCore", targets: ["AverageHumanCore"]),
    ],
    dependencies: [
        // Encrypts the local mail store (AES-256). Pinned to an exact, checksum-verified release from Zetetic.
        .package(url: "https://github.com/sqlcipher/SQLCipher.swift.git", exact: "4.19.0"),
    ],
    targets: [
        // Everything that isn't UI: storage, Gmail, sync, MIME, search, tagging.
        .target(
            name: "AverageHumanCore",
            dependencies: [.product(name: "SQLCipher", package: "SQLCipher.swift")],
            cSettings: [.define("SQLITE_HAS_CODEC")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The SwiftUI app.
        .executableTarget(
            name: "AverageHuman",
            dependencies: ["AverageHumanCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The local MCP server, shipped inside AverageHuman.app.
        .executableTarget(
            name: "AverageHumanMCP",
            dependencies: ["AverageHumanCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "AverageHumanAppTests", dependencies: ["AverageHuman", "AverageHumanCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(
            name: "AverageHumanCoreTests",
            dependencies: ["AverageHumanCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
