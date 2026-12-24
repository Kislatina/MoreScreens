// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MoreScreens",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "MoreScreens", targets: ["MoreScreens"]),
        .executable(name: "morescreens-mcp", targets: ["ScreenMCP"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        .target(name: "ScreenCore"),
        .executableTarget(
            name: "MoreScreens",
            dependencies: ["ScreenCore", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .executableTarget(name: "ScreenMCP", dependencies: ["ScreenCore"]),
        .testTarget(name: "ScreenCoreTests", dependencies: ["ScreenCore"]),
        .testTarget(name: "MoreScreensTests", dependencies: ["MoreScreens"]),
    ],
    swiftLanguageModes: [.v5]
)
