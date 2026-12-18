// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Usager",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "UsagerCore"),
        .executableTarget(name: "Usager", dependencies: ["UsagerCore"]),
        .executableTarget(name: "usager-probe", dependencies: ["UsagerCore"]),
    ]
)
