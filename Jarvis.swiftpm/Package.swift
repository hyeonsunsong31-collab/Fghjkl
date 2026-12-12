// swift-tools-version: 5.9

// Kyora - on-device agentic AI for iPad and iPhone (Swift Playground or Xcode).
// Keep this file plain ASCII: Swift Playground reads the evaluated manifest back
// as text, and non-ASCII characters here can make loading fail
// ("CouldNotFindNullRecordSeparator").
// If Swift Playground rewrites this file after you edit the app settings, add the
// additionalInfoPlistContentFilePath line back (background audio, kyora:// links).
//
// Two modules: KyoraCore (Sources/KyoraCore: the platform-independent core) and
// AppModule (Sources/AppModule: the app). Swift Playground compiles each module on
// its own, so no single compile has to hold the whole app in memory at once.

import PackageDescription
import AppleProductTypes

let package = Package(
    name: "Kyora",
    platforms: [
        .iOS("26.0")
    ],
    products: [
        .library(
            name: "KyoraCore",
            targets: ["KyoraCore"]
        ),
        .iOSApplication(
            name: "Kyora",
            targets: ["AppModule"],
            bundleIdentifier: "com.jarvis.local.assistant",
            displayVersion: "1.0",
            bundleVersion: "1",
            appIcon: .placeholder(icon: .sparkle),
            accentColor: .presetColor(.cyan),
            supportedDeviceFamilies: [
                .pad,
                .phone
            ],
            supportedInterfaceOrientations: [
                .portrait,
                .landscapeRight,
                .landscapeLeft,
                .portraitUpsideDown(.when(deviceFamilies: [.pad]))
            ],
            capabilities: [
                .microphone(purposeString: "Kyora listens for the wake phrase and your voice commands."),
                .speechRecognition(purposeString: "Kyora turns your speech into text on this device."),
                .camera(purposeString: "Kyora sees what you show it during a conversation and follows your hand gestures in 3D."),
                .photoLibrary(purposeString: "Kyora looks at the screenshots and photos you share with it and keeps a Kyora Space album."),
                .photoLibraryAdd(purposeString: "Kyora saves 3D workspace snapshots and the videos it makes to your photos."),
                .contacts(purposeString: "Kyora finds the people you ask it to call or message."),
                .calendars(purposeString: "Kyora reads and adds calendar events when you ask."),
                .reminders(purposeString: "Kyora reads and adds reminders when you ask."),
                .locationWhenInUse(purposeString: "Kyora uses your location for directions and local answers."),
                .bluetoothAlways(purposeString: "Kyora connects to Bluetooth accessories you ask it to use."),
                .mediaLibrary(purposeString: "Kyora plays songs from your music library when you ask."),
                .outgoingNetworkConnections()
            ],
            appCategory: .productivity,
            additionalInfoPlistContentFilePath: "Info-Extra.plist"
        )
    ],
    targets: [
        .target(
            name: "KyoraCore",
            dependencies: []
        ),
        .executableTarget(
            name: "AppModule",
            dependencies: ["KyoraCore"],
            resources: [
                .process("Resources")
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
