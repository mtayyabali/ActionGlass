// swift-tools-version: 6.2
import PackageDescription

var targets: [Target] = [
    .target(name: "ActionGlassCore"),
    .testTarget(name: "ActionGlassCoreTests", dependencies: ["ActionGlassCore"]),
]

// The app needs AppKit. Leaving it out elsewhere lets CI test the core on cheap Linux runners.
#if os(macOS)
targets.append(
    .executableTarget(
        name: "ActionGlass",
        dependencies: ["ActionGlassCore"],
        swiftSettings: [.defaultIsolation(MainActor.self)]
    )
)
#endif

let package = Package(
    name: "ActionGlass",
    platforms: [.macOS(.v26)],
    targets: targets
)
