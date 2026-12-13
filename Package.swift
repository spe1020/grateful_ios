// swift-tools-version: 6.2
// Grateful Day iOS — Phase 0 foundations (no UI).
import PackageDescription

let package = Package(
    name: "GratefulDayKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "NostrCore", targets: ["NostrCore"]),
        .library(name: "DailyContent", targets: ["DailyContent"]),
        .library(name: "GratefulDayCore", targets: ["GratefulDayCore"]),
        .library(name: "CommunityCore", targets: ["CommunityCore"]),
    ],
    dependencies: [
        // Exact pin: THIRD_PARTY_NOTICES.md §2–4 are taken from this version.
        .package(url: "https://github.com/21-DOT-DEV/swift-secp256k1", exact: "0.23.0"),
    ],
    targets: [
        .target(
            name: "NostrCore",
            dependencies: [.product(name: "P256K", package: "swift-secp256k1")]
        ),
        // The day's content and the local date that picks it. No dependencies,
        // on purpose: the widget links this and must never carry key code.
        .target(
            name: "DailyContent",
            resources: [.process("Resources/wisdom.json"), .process("Resources/affirmations.json"), .process("Resources/readers.json")]
        ),
        .target(
            name: "GratefulDayCore",
            dependencies: ["DailyContent", "NostrCore"]
        ),
        // Rules for reading public posts. NostrCore only, on purpose: it must
        // never reach the journal, an account or a key
        // (scripts/check_community_core.py).
        .target(
            name: "CommunityCore",
            dependencies: ["NostrCore"]
        ),
        .testTarget(
            name: "NostrCoreTests",
            dependencies: ["NostrCore"],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "GratefulDayCoreTests",
            dependencies: ["DailyContent", "GratefulDayCore", "NostrCore"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "CommunityCoreTests",
            dependencies: ["CommunityCore", "NostrCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
