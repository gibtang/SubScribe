// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SubScribe",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "SubScribeCore"),
        .executableTarget(
            name: "SubScribe",
            dependencies: ["SubScribeCore"],
            resources: [
                .copy("Resources/claude.svg"),
                .copy("Resources/openai.svg"),
                .copy("Resources/zai.svg"),
            ]
        ),
        .executableTarget(name: "subscribe-probe", dependencies: ["SubScribeCore"]),
    ]
)
