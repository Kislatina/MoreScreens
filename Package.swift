// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MoreScreens",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "MoreScreens", targets: ["MoreScreens"]),
        .executable(name: "morescreens-mcp", targets: ["ScreenMCP"]),
    ],
    targets: [
        .target(name: "ScreenCore"),
        .executableTarget(name: "MoreScreens", dependencies: ["ScreenCore"]),
        .executableTarget(name: "ScreenMCP", dependencies: ["ScreenCore"]),
        .testTarget(name: "ScreenCoreTests", dependencies: ["ScreenCore"]),
    ],
    swiftLanguageModes: [.v5]
)
