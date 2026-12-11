// swift-tools-version: 6.4
// SPDX-License-Identifier: GPL-2.0-or-later
import PackageDescription

/// Settings every SwiftQuake module compiles with. Strictness is a project rule, not a per-target choice.
let strictSwiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .treatAllWarnings(as: .error),
]

let package = Package(
    name: "SwiftQuakeEngine",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "QuakeFoundation", targets: ["QuakeFoundation"]),
        .library(name: "QuakeCommands", targets: ["QuakeCommands"]),
        .library(name: "QuakeHost", targets: ["QuakeHost"]),
        .library(name: "QuakeAssets", targets: ["QuakeAssets"]),
        .library(name: "QuakeImages", targets: ["QuakeImages"]),
        .library(name: "QuakeVM", targets: ["QuakeVM"]),
        .library(name: "QuakeClient", targets: ["QuakeClient"]),
        .library(name: "QuakeServer", targets: ["QuakeServer"]),
        .library(name: "QuakeNetworking", targets: ["QuakeNetworking"]),
        .library(name: "QuakeSoftwareRenderer", targets: ["QuakeSoftwareRenderer"]),
        .library(name: "QuakeMetalRenderer", targets: ["QuakeMetalRenderer"]),
        .executable(name: "quaketool", targets: ["quaketool"]),
        // Test-only: lets the app test target share retail-data discovery and tags.
        .library(name: "QuakeTestSupport", targets: ["QuakeTestSupport"]),
    ],
    targets: [
        .target(name: "QuakeFoundation", swiftSettings: strictSwiftSettings),
        .target(
            name: "QuakeCommands",
            dependencies: ["QuakeFoundation"],
            swiftSettings: strictSwiftSettings
        ),
        .target(
            name: "QuakeHost",
            dependencies: [
                "QuakeClient", "QuakeServer", "QuakeNetworking", "QuakeVM", "QuakeAssets", "QuakeCommands",
                "QuakeFoundation",
            ],
            swiftSettings: strictSwiftSettings
        ),
        .target(
            name: "QuakeAssets",
            dependencies: ["QuakeFoundation"],
            swiftSettings: strictSwiftSettings
        ),
        .target(
            name: "QuakeImages",
            dependencies: ["QuakeAssets", "QuakeFoundation"],
            swiftSettings: strictSwiftSettings
        ),
        .target(
            name: "QuakeVM",
            dependencies: ["QuakeAssets", "QuakeFoundation"],
            swiftSettings: strictSwiftSettings
        ),
        .target(
            name: "QuakeClient",
            dependencies: ["QuakeAssets", "QuakeCommands", "QuakeFoundation"],
            swiftSettings: strictSwiftSettings
        ),
        .target(
            name: "QuakeServer",
            dependencies: ["QuakeVM", "QuakeAssets", "QuakeCommands", "QuakeNetworking", "QuakeFoundation"],
            swiftSettings: strictSwiftSettings
        ),
        .target(
            name: "QuakeNetworking",
            dependencies: ["QuakeFoundation"],
            swiftSettings: strictSwiftSettings
        ),
        .target(
            name: "QuakeSoftwareRenderer",
            dependencies: ["QuakeClient", "QuakeAssets", "QuakeFoundation"],
            swiftSettings: strictSwiftSettings
        ),
        .target(
            name: "QuakeMetalRenderer",
            dependencies: ["QuakeSoftwareRenderer", "QuakeClient", "QuakeAssets", "QuakeFoundation"],
            swiftSettings: strictSwiftSettings
        ),
        .executableTarget(
            name: "quaketool",
            dependencies: [
                "QuakeSoftwareRenderer", "QuakeMetalRenderer", "QuakeClient", "QuakeHost", "QuakeVM", "QuakeAssets",
                "QuakeImages", "QuakeFoundation",
            ],
            swiftSettings: strictSwiftSettings
        ),

        .target(
            name: "QuakeTestSupport",
            dependencies: ["QuakeFoundation"],
            path: "Tests/QuakeTestSupport",
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "QuakeTestSupportTests",
            dependencies: ["QuakeTestSupport"],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "QuakeFoundationTests",
            dependencies: ["QuakeFoundation", "QuakeTestSupport"],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "QuakeCommandsTests",
            dependencies: ["QuakeCommands", "QuakeFoundation", "QuakeTestSupport"],
            resources: [.copy("Fixtures")],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "QuakeHostTests",
            dependencies: [
                "QuakeHost", "QuakeServer", "QuakeClient", "QuakeNetworking", "QuakeVM", "QuakeAssets",
                "QuakeCommands", "QuakeFoundation", "QuakeTestSupport",
            ],
            resources: [.copy("Fixtures")],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "QuakeAssetsTests",
            dependencies: ["QuakeAssets", "QuakeFoundation", "QuakeTestSupport"],
            resources: [.copy("Fixtures")],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "QuakeImagesTests",
            dependencies: ["QuakeImages", "QuakeAssets", "QuakeFoundation", "QuakeTestSupport"],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "QuakeVMTests",
            dependencies: ["QuakeVM", "QuakeAssets", "QuakeFoundation", "QuakeTestSupport"],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "QuakeClientTests",
            dependencies: ["QuakeClient", "QuakeAssets", "QuakeFoundation", "QuakeHost", "QuakeTestSupport"],
            resources: [.copy("Fixtures")],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "QuakeServerTests",
            dependencies: [
                "QuakeServer", "QuakeNetworking", "QuakeVM", "QuakeAssets", "QuakeFoundation", "QuakeTestSupport",
            ],
            resources: [.copy("Fixtures")],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "QuakeNetworkingTests",
            dependencies: ["QuakeNetworking", "QuakeFoundation", "QuakeTestSupport"],
            resources: [.copy("Fixtures")],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "QuakeSoftwareRendererTests",
            dependencies: [
                "QuakeSoftwareRenderer", "QuakeClient", "QuakeAssets", "QuakeFoundation", "QuakeHost",
                "QuakeTestSupport",
            ],
            resources: [.copy("Fixtures")],
            swiftSettings: strictSwiftSettings
        ),
        .testTarget(
            name: "QuakeMetalRendererTests",
            dependencies: [
                "QuakeMetalRenderer", "QuakeSoftwareRenderer", "QuakeClient", "QuakeAssets", "QuakeFoundation",
                "QuakeHost", "QuakeTestSupport",
            ],
            swiftSettings: strictSwiftSettings
        ),
    ],
    swiftLanguageModes: [.v6]
)
