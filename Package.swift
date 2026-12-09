// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "WisperKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "WisperKitCore", targets: ["WisperKitCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "1.1.1"),
        // Parakeet (Core ML). Traits vides : ni TTS, ni diarisation, ni normalisation NeMo, seulement l'ASR.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.6", traits: []),
    ],
    targets: [
        // Cœur : audio, transcription, machine à états, insertion de texte.
        // L'app SwiftUI (App/WisperKit) est un target Xcode séparé (project.yml XcodeGen).
        .target(name: "WisperKitCore", dependencies: [
            .product(name: "WhisperKit", package: "WhisperKit"),
            .product(name: "FluidAudio", package: "FluidAudio"),
        ]),
        .testTarget(name: "WisperKitCoreTests", dependencies: ["WisperKitCore"]),
    ]
)
