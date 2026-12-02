// swift-tools-version: 5.9
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "TunkiCross",
    platforms: [
        .iOS("16.0"),
        .macOS("13.0")
    ],
    products: [
        .iOSApplication(
            name: "TunkiCross",
            targets: ["AppModule"],
            bundleIdentifier: "com.colemancda.tunkicross",
            teamIdentifier: "",
            displayVersion: "1.0",
            bundleVersion: "1",
            appIcon: .asset("AppIcon"),
            accentColor: .presetColor(.orange),
            supportedDeviceFamilies: [.pad, .phone],
            supportedInterfaceOrientations: [
                .portrait,
                .landscapeRight,
                .landscapeLeft
            ],
            // Declares game controller support (extended gamepads).
            additionalInfoPlistContentFilePath: "Info-additions.plist"
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: ".",
            exclude: ["README.md", "Info-additions.plist", "TunkiCross.entitlements"],
            resources: [
                .process("Resources")
            ]
        )
    ]
)
