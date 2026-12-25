// swift-tools-version:5.10
import PackageDescription
let package = Package(
    name: "KiteCore", platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "KiteCore", targets: ["KiteCore"]), .library(name: "KiteVoice", targets: ["KiteVoice"]),
               .library(name: "KiteSim", targets: ["KiteSim"])],
    dependencies: [.package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8")],
    targets: [
        .target(name: "KiteCore"),
        .target(name: "KiteSim", dependencies: ["KiteCore"]),
        .executableTarget(name: "kite-sim", dependencies: ["KiteCore", "KiteSim"]),
        .target(name: "KiteVoice", dependencies: ["KiteCore", "FluidAudio"]),
        .executableTarget(name: "kite-voices", dependencies: ["KiteCore", "KiteVoice"]),
        .testTarget(name: "KiteVoiceTests", dependencies: ["KiteCore", "KiteVoice"], resources: [.copy("Recordings")]),
        .testTarget(name: "KiteCoreTests", dependencies: ["KiteCore", "KiteSim"]),
    ])
