// swift-tools-version:5.9
import PackageDescription

// FaderCore is plain Swift (gain curve, EQ filters, the per-app sound path, saved
// settings), so it builds and tests anywhere. The app itself is macOS only.
var targets: [Target] = [
    .target(name: "FaderCore", path: "Sources/FaderCore"),
    .testTarget(name: "FaderCoreTests", dependencies: ["FaderCore"], path: "Tests/FaderCoreTests"),
]

var products: [Product] = [
    .library(name: "FaderCore", targets: ["FaderCore"]),
]

#if os(macOS)
targets.append(
    .executableTarget(
        name: "Fader",
        dependencies: ["FaderCore"],
        path: "Sources/Fader",
        linkerSettings: [
            .linkedFramework("AppKit"),
            .linkedFramework("CoreAudio"),
            .linkedFramework("AudioToolbox"),
            .linkedFramework("ServiceManagement"),
        ]
    )
)
products.append(.executable(name: "Fader", targets: ["Fader"]))
#endif

let package = Package(
    name: "Fader",
    platforms: [.macOS("14.2")],
    products: products,
    targets: targets
)
