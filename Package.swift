// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Usager",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "UsagerCore"),
        .executableTarget(
            name: "Usager",
            dependencies: ["UsagerCore"],
            resources: [
                .copy("Resources/claude.svg"),
                .copy("Resources/openai.svg"),
                .copy("Resources/zai.svg"),
            ]
        ),
        .executableTarget(name: "usager-probe", dependencies: ["UsagerCore"]),
    ]
)
