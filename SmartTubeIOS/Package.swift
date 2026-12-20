// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "SmartTubeIOS",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
        .tvOS(.v17),
    ],
    products: [
        // Cross-platform core: models + InnerTube/SponsorBlock services (Foundation only).
        .library(
            name: "SmartTubeIOSCore",
            targets: ["SmartTubeIOSCore"]
        ),
        // SwiftUI UI layer (iOS/iPadOS/macOS).
        .library(name: "SmartTubeIOS", targets: ["SmartTubeIOS"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/firebase/firebase-ios-sdk",
            from: "12.0.0"
        ),
        // Required by the Google Cast 4.8.6 binary (its podspec lists
        // GTMSessionFetcher unpinned; the static archive references
        // `GTMSessionFetcherService`/`kGTMSessionFetcherStatusDomain`,
        // which failed the app link without it). Official Google SPM
        // package, iOS-conditioned like the Cast binary itself.
        .package(
            url: "https://github.com/google/gtm-session-fetcher",
            from: "5.0.0"
        ),
    ],
    targets: [
        // MARK: Core – iOS, macOS (Foundation only)
        .target(
            name: "SmartTubeIOSCore",
            dependencies: [],
            path: "Sources/SmartTubeIOSCore",
            swiftSettings: [.swiftLanguageMode(.v6), .define("ENABLE_DOWNLOADS")]
        ),
        // MARK: UI – iOS/iPadOS/macOS (SwiftUI)
        .target(
            name: "SmartTubeIOS",
            dependencies: [
                "SmartTubeIOSCore",
                .product(name: "FirebaseCrashlytics", package: "firebase-ios-sdk"),
                // V3 cast-send: Google Cast iOS Sender SDK. The xcframework
                // ships iOS slices only (device + simulator), so the
                // dependency is iOS-only; macOS/tvOS builds never link it
                // and `CastController` reports `.unavailable` there.
                .target(name: "GoogleCast", condition: .when(platforms: [.iOS])),
                .product(
                    name: "GTMSessionFetcher",
                    package: "gtm-session-fetcher",
                    condition: .when(platforms: [.iOS])
                ),
            ],
            path: "Sources/SmartTubeIOS",
            resources: [
                .process("Localizable.xcstrings"),
                .copy("Resources/yt.solver.lib.min.js"),
                .copy("Resources/yt.solver.core.min.js"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6), .define("ENABLE_DOWNLOADS")],
            linkerSettings: [
                // System frameworks the static GoogleCast binary references
                // that its module map does not autolink (the CocoaPod lists
                // the same set). iOS-only, matching the dependency above.
                .linkedFramework("AVFoundation", .when(platforms: [.iOS])),
                .linkedFramework("AVKit", .when(platforms: [.iOS])),
                .linkedFramework("AVRouting", .when(platforms: [.iOS])),
                .linkedFramework("AudioToolbox", .when(platforms: [.iOS])),
                .linkedFramework("CoreData", .when(platforms: [.iOS])),
                .linkedFramework("CoreMedia", .when(platforms: [.iOS])),
                .linkedFramework("Network", .when(platforms: [.iOS])),
                .linkedLibrary("c++", .when(platforms: [.iOS])),
            ]
        ),
        // MARK: Google Cast SDK (V3 cast-send) – official Google binary
        //
        // Google publishes no SPM git repository for the Cast iOS SDK
        // (there is no google/GoogleCastSDKiOS); the official
        // distribution is the static xcframework zip below — the same
        // archive the `google-cast-sdk` CocoaPod vendors from
        // dl.google.com. SwiftPM resolves the nested
        // `GoogleCast.xcframework` inside it directly (verified with
        // `swift package resolve` + an iOS-simulator build, 2026-12-20).
        .binaryTarget(
            name: "GoogleCast",
            url: "https://dl.google.com/dl/chromecast/sdk/ios/GoogleCastSDK-ios-4.8.6_static.zip",
            checksum: "e1fe7fd6f2bf4b58e830d378fafc435d159bd755f7ee20fd3033aa1ce313cd6e"
        ),
        // MARK: Tests
        .testTarget(
            name: "SmartTubeIOSTests",
            dependencies: ["SmartTubeIOSCore", "SmartTubeIOS"],
            path: "Tests/SmartTubeIOSTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
