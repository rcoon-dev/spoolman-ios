// swift-tools-version: 6.0
// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import PackageDescription

// Pure logic for the Spoolman app: models, REST client, formatting, drafts and rules, the
// server registry, and the Keychain secret store. No UIKit or SwiftUI, and Apple-only frameworks
// (Security) sit behind `#if canImport`, so `swift test` runs on Linux too.
let strict: [SwiftSetting] = [
    .enableExperimentalFeature("StrictConcurrency"),
]

let package = Package(
    name: "SpoolmanKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SpoolmanKit", targets: ["SpoolmanKit"]),
    ],
    targets: [
        .target(name: "SpoolmanKit", swiftSettings: strict),
        .testTarget(
            name: "SpoolmanKitTests",
            dependencies: ["SpoolmanKit"],
            resources: [.copy("Fixtures")],
            swiftSettings: strict
        ),
    ],
    swiftLanguageModes: [.v5]
)
