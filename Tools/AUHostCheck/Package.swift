// swift-tools-version: 6.0
import PackageDescription

// 61 · AUHostCheck (group U; BUILD61_ARCHITECT §A3.7, §B4): a macOS CI check that drives Apple's built-in AU
// instruments through the app's hosted-instrument render function. `run.sh` copies that function's file
// (AudioRuntime/HostedUnitRender.swift) into Sources/AUHostCheck/Shared before building, so the check exercises the
// exact code the app ships; build through `run.sh`, not `swift build` alone.
let package = Package(
    name: "AUHostCheck",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Packages/MusicDomain")],
    targets: [
        .executableTarget(
            name: "AUHostCheck",
            dependencies: [.product(name: "MusicDomain", package: "MusicDomain"), .product(name: "AudioDSP", package: "MusicDomain")]
        )
    ]
)
