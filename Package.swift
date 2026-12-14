// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "JPTalk",
    platforms: [.macOS("26.0")],
    dependencies: [
        // Local speaker recognition (who is talking). Only the Diarizer part is included.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.17.7", traits: ["Diarizer"])
    ],
    targets: [
        .executableTarget(
            name: "JPTalk",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio")
            ],
            path: "Sources/JPTalk"
        )
    ],
    swiftLanguageModes: [.v5]
)
