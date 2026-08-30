// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacVoiceAI",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(
            name: "MacVoiceAI",
            targets: ["MacVoiceAI"]
        )
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "MacVoiceAI",
            dependencies: [],
            path: "Sources/MacVoiceAI",
            resources: []
        )
    ]
)
