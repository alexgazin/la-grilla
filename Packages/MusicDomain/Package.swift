// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "MusicDomain",
    // iOS 26 is the minimum. `.iOS(.v26)` needs tools 6.2; the string form also builds on the
    // Linux 6.1 toolchain used for host tests.
    platforms: [.iOS("26.0"), .macOS(.v13)],
    products: [.library(name: "MusicDomain", targets: ["MusicDomain"]), .library(name: "AudioDSP", targets: ["AudioDSP"])],
    targets: [
        // 60: WORLD (modified BSD) and Signalsmith Stretch (MIT) are vendored in ThirdParty and compiled
        // with the kernel (group T); their pinned commits and local patches are in the READMEs there.
        .target(name: "AudioDSP",
                exclude: ["ThirdParty/world/README.md", "ThirdParty/world/LICENSE.txt", "ThirdParty/signalsmith/README.md",
                          "ThirdParty/signalsmith/LICENSE.txt", "ThirdParty/signalsmith/signalsmith-linear/LICENSE.txt"],
                publicHeadersPath: "include",
                cxxSettings: [.headerSearchPath("ThirdParty/world/src")]),
        .target(name: "MusicDomain", dependencies: ["AudioDSP"]),
        // 59: the synthetic voice corpus (group E) is test-only: not a product, so it never ships.
        .target(name: "VoiceCorpus", dependencies: ["AudioDSP"], publicHeadersPath: "include"),
        // 60: the loop generator (group R) runs in CI (`swift run LoopForge verify`); not a product, so the
        // app never links it.
        .executableTarget(name: "LoopForge", dependencies: ["MusicDomain"]),
        // 58: build-57 goldens are read and rewritten in place (#filePath), not bundled.
        .testTarget(name: "MusicDomainTests", dependencies: ["MusicDomain", "AudioDSP", "VoiceCorpus"], exclude: ["Fixtures"])
    ],
    cxxLanguageStandard: .cxx17
)
