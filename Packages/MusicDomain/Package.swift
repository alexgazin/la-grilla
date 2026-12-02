// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "MusicDomain",
    // iOS 26 is the minimum. `.iOS(.v26)` needs tools 6.2; the string form also builds on the
    // Linux 6.1 toolchain used for host tests.
    platforms: [.iOS("26.0"), .macOS(.v13)],
    products: [.library(name: "MusicDomain", targets: ["MusicDomain"]), .library(name: "AudioDSP", targets: ["AudioDSP"])],
    targets: [
        .target(name: "AudioDSP", publicHeadersPath: "include"),
        .target(name: "MusicDomain", dependencies: ["AudioDSP"]),
        // 59: the synthetic voice corpus (group E) is test-only: not a product, so it never ships.
        .target(name: "VoiceCorpus", dependencies: ["AudioDSP"], publicHeadersPath: "include"),
        // 58: build-57 goldens are read and rewritten in place (#filePath), not bundled.
        .testTarget(name: "MusicDomainTests", dependencies: ["MusicDomain", "AudioDSP", "VoiceCorpus"], exclude: ["Fixtures"])
    ],
    cxxLanguageStandard: .cxx17
)
