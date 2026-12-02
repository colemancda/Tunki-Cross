// swift-tools-version: 6.0

// Tunki Cross on Linux: SwiftUI is Cacao, and SceneKit is swift-scene's.
//
// The iOS app is TunkiCross.swiftpm, whose manifest needs Xcode or Swift Playgrounds, and the macOS and tvOS apps
// are in TunkiCross.xcodeproj. This manifest builds the same sources with `swift build` on Linux. SwiftPM only
// takes paths inside the package, which is why it's at the repository's root. See Docs/Linux.md.

import PackageDescription

/// The iOS package, whose sources and resources are shared.
let app = "TunkiCross.swiftpm"

let package = Package(
    name: "TunkiCross",
    products: [
        .executable(name: "TunkiCross", targets: ["TunkiCross"]),
    ],
    dependencies: [
        // Both move daily: move them on purpose, through Package.resolved.
        .package(url: "https://github.com/PureSwift/Cacao.git", branch: "develop"),
        .package(url: "https://github.com/PureSwift/swift-scene.git", branch: "master"),
        // The game's font is added to fontconfig, which Cacao's text finds fonts through.
        .package(url: "https://github.com/PureSwift/FontConfig.git", from: "2.0.0"),
        // SDL_mixer plays the sounds; the package is the one Cacao's SDL comes from.
        .package(url: "https://github.com/PureSwift/SDL.git", from: "3.3.0"),
    ],
    targets: [
        // The game: the app's sources, with their Apple-only parts behind `#if canImport(...)`, and the Linux
        // ones from Sources/Linux in their place.
        .executableTarget(
            name: "TunkiCross",
            dependencies: [
                .product(name: "SwiftUI", package: "Cacao"),
                .product(name: "CacaoHost", package: "Cacao"),
                .product(name: "SceneKit", package: "swift-scene"),
                .product(name: "FontConfig", package: "FontConfig"),
                .product(name: "SDL3Swift", package: "SDL"),
                .product(name: "CSDL3Mixer", package: "SDL"),
            ],
            path: ".",
            exclude: [
                "Assets",
                "Docs",
                "LICENSE",
                "README.md",
                "Tools",
                "TunkiCross.xcodeproj",
                "\(app)/Package.swift",
                "\(app)/README.md",
                "\(app)/Info-additions.plist",
                "\(app)/TunkiCross.entitlements",
                "\(app)/Assets.xcassets",
                // Linux plays the Ogg Vorbis copies in Resources/Linux/Sounds instead.
                "\(app)/Resources/Sounds",
            ],
            sources: [
                "\(app)/Sources",
                "Sources/Linux",
            ],
            resources: [
                // Flattened into the bundle, as in the app, where the code looks them up by name.
                .process("\(app)/Resources"),
                .process("Resources/Linux/Sounds"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
