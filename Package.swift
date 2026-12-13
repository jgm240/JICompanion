// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "JICompanion",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure protocol + parsing code, no UI, unit-testable.
        .target(name: "CompanionKit", path: "Sources/CompanionKit"),
        .executableTarget(name: "JICompanion", dependencies: ["CompanionKit"],
                          path: "Sources/JICompanion"),
        // WidgetKit extension: built as an executable whose entry point is the extension host, then packaged by build-app.sh.
        .executableTarget(name: "JICompanionWidgets", dependencies: ["CompanionKit"], path: "Sources/JICompanionWidgets",
                          swiftSettings: [.unsafeFlags(["-application-extension"])],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"]),
                                           .linkedFramework("WidgetKit"), .linkedFramework("SwiftUI")]),
        // Quick Look preview extension for .gpx / .fit files (packaged by build-app.sh).
        .executableTarget(name: "JICompanionPreview", dependencies: ["CompanionKit"], path: "Sources/JICompanionPreview",
                          swiftSettings: [.unsafeFlags(["-application-extension"])],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"]),
                                           .linkedFramework("QuickLookUI"), .linkedFramework("AppKit")]),
        .testTarget(name: "CompanionKitTests", dependencies: ["CompanionKit"],
                    path: "Tests/CompanionKitTests"),
    ]
)
