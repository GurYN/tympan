// swift-tools-version:6.2
import PackageDescription

let package = Package(
  name: "Tympan",
  platforms: [.macOS(.v15)],
  products: [
    .library(name: "TympanCore", targets: ["TympanCore"]),
    .library(name: "TympanAudio", targets: ["TympanAudio"]),
    .library(name: "TympanEngine", targets: ["TympanEngine"]),
    .library(name: "TympanHistory", targets: ["TympanHistory"]),
    .library(name: "TympanDiarization", targets: ["TympanDiarization"]),
    .library(name: "TympanSubtitles", targets: ["TympanSubtitles"]),
    .executable(name: "tympan", targets: ["tympan"]),
  ],
  dependencies: [
    // 1.1.2 loads the Phonon-2.5 folder; PhononEngine adds the manifest's leading pad.
    .package(url: "https://github.com/fermionresearch/phonon-coreml", exact: "1.1.2"),
    .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
    .package(url: "https://github.com/groue/GRDB.swift", from: "7.12.1"),
    // Only the diarization of the library: its speech synthesis and text normalization, which
    // Tympan does not use, stay out of the app.
    .package(
      url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.7", traits: ["Diarizer"]),
  ],
  targets: [
    .target(name: "TympanCore"),
    .target(name: "TympanAudio"),
    .target(
      name: "TympanEngine",
      dependencies: [
        "TympanCore",
        .product(name: "PhononCoreML", package: "phonon-coreml"),
      ]
    ),
    .target(
      name: "TympanHistory",
      dependencies: [
        "TympanCore",
        .product(name: "GRDB", package: "GRDB.swift"),
      ]
    ),
    .target(
      name: "TympanDiarization",
      dependencies: [
        "TympanCore",
        .product(name: "FluidAudio", package: "FluidAudio"),
      ]
    ),
    .target(name: "TympanSubtitles", dependencies: ["TympanCore"]),
    .executableTarget(
      name: "tympan",
      dependencies: [
        "TympanCore",
        "TympanAudio",
        "TympanEngine",
        "TympanDiarization",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ]
    ),
    .testTarget(name: "TympanCoreTests", dependencies: ["TympanCore"]),
    .testTarget(name: "TympanAudioTests", dependencies: ["TympanAudio"]),
    .testTarget(name: "TympanSubtitlesTests", dependencies: ["TympanCore", "TympanSubtitles"]),
    .testTarget(name: "TympanHistoryTests", dependencies: ["TympanCore", "TympanHistory"]),
    .testTarget(
      name: "TympanEngineTests",
      dependencies: ["TympanCore", "TympanAudio", "TympanEngine"],
      resources: [.copy("Fixtures")]
    ),
  ]
)
