// swift-tools-version:5.9
import PackageDescription

// TaandCore holds every decision that doesn't need a Mac, so it builds and
// is checked anywhere. The app itself only exists on macOS.
var targets: [Target] = [
    .target(name: "TaandCore"),
    .executableTarget(name: "taand-check", dependencies: ["TaandCore"]),
]
#if os(macOS)
targets.append(.executableTarget(name: "Taand", dependencies: ["TaandCore"]))
#endif

let package = Package(name: "Taand", platforms: [.macOS(.v14)], targets: targets)
