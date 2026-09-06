// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ScreenDraw",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "ScreenDraw", targets: ["ScreenDraw"])
    ],
    targets: [
        .target(
            name: "ScreenDrawCore",
            path: "Sources/ScreenDrawCore"
        ),
        .executableTarget(
            name: "ScreenDraw",
            dependencies: ["ScreenDrawCore"],
            path: "Sources/ScreenDraw"
        ),
        .executableTarget(
            name: "ScreenDrawStateTests",
            dependencies: ["ScreenDrawCore"],
            path: "Tests/ScreenDrawTests"
        )
    ]
)
