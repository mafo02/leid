// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Leid",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "LeidApp",
            path: "Sources/LeidApp"
        ),
        .testTarget(
            name: "LeidAppTests",
            dependencies: ["LeidApp"],
            path: "Tests/LeidAppTests"
        )
    ]
)
