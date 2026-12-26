// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "pico-connect-macos",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "PicoConnectCore",
            targets: ["PicoConnectCore"]
        ),
        .executable(
            name: "pico-connect-macos",
            targets: ["PicoConnectCLI"]
        ),
        .executable(
            name: "PicoConnectMenuBar",
            targets: ["PicoConnectMenuBar"]
        ),
    ],
    targets: [
        .target(
            name: "CGVirtualDisplayBridge",
            path: "Sources/CGVirtualDisplayBridge",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Foundation"),
            ]
        ),
        .target(
            name: "PicoConnectCore",
            dependencies: ["CGVirtualDisplayBridge"],
            path: "Sources/PicoConnectCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("Foundation"),
                .linkedFramework("Network"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("VideoToolbox"),
            ]
        ),
        .executableTarget(
            name: "PicoConnectCLI",
            dependencies: ["PicoConnectCore"],
            path: "Sources/PicoConnectCLI"
        ),
        .executableTarget(
            name: "PicoConnectMenuBar",
            dependencies: ["PicoConnectCore"],
            path: "Sources/PicoConnectMenuBar"
        ),
        .testTarget(
            name: "PicoConnectTests",
            dependencies: ["PicoConnectCore"],
            path: "Tests/PicoConnectTests"
        ),
    ]
)
