// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "apple-vision-mcp",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "VisionMCPCore"),
        .executableTarget(
            name: "apple-vision-mcp",
            dependencies: ["VisionMCPCore"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(name: "VisionMCPCoreTests", dependencies: ["VisionMCPCore"]),
    ]
)
