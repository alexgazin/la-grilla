// swift-tools-version: 6.0
import PackageDescription

/// 60 · Build settings of the vendored speech code (group G): the ggml CPU backend with its pinned version
/// strings and POSIX feature macros, as ggml's own CMake sets them.
let speechSettings: (c: [CSetting], cxx: [CXXSetting]) = {
    let paths = ["ThirdParty/ggml/include", "ThirdParty/ggml/src", "ThirdParty/ggml/src/ggml-cpu", "ThirdParty/whisper.cpp/include"]
    let values: [(String, String?)] = [("GGML_USE_CPU", nil), ("GGML_USE_LLAMAFILE", nil), ("WHISPER_VERSION", "\"1.9.4\""),
                                       ("_XOPEN_SOURCE", "600")]
    let apple: [Platform] = [.iOS, .macOS]
    var c: [CSetting] = paths.map { .headerSearchPath($0) } + values.map { .define($0.0, to: $0.1) }
    var cxx: [CXXSetting] = paths.map { .headerSearchPath($0) } + values.map { .define($0.0, to: $0.1) }
    c += [.define("_GNU_SOURCE", .when(platforms: [.linux])), .define("_DARWIN_C_SOURCE", .when(platforms: apple)),
          .define("GGML_USE_ACCELERATE", .when(platforms: apple)), .define("ACCELERATE_NEW_LAPACK", .when(platforms: apple)),
          .define("ACCELERATE_LAPACK_ILP64", .when(platforms: apple))]
    cxx += [.define("_GNU_SOURCE", .when(platforms: [.linux])), .define("_DARWIN_C_SOURCE", .when(platforms: apple)),
            .define("GGML_USE_ACCELERATE", .when(platforms: apple)), .define("ACCELERATE_NEW_LAPACK", .when(platforms: apple)),
            .define("ACCELERATE_LAPACK_ILP64", .when(platforms: apple))]
    return (c, cxx)
}()
let package = Package(
    name: "MusicDomain",
    // iOS 26 is the minimum. `.iOS(.v26)` needs tools 6.2; the string form also builds on the
    // Linux 6.1 toolchain used for host tests.
    platforms: [.iOS("26.0"), .macOS(.v13)],
    products: [.library(name: "MusicDomain", targets: ["MusicDomain"]), .library(name: "AudioDSP", targets: ["AudioDSP"]),
               .library(name: "SpeechDSP", targets: ["SpeechDSP"])],
    targets: [
        // 60: WORLD (modified BSD) and Signalsmith Stretch (MIT) are vendored in ThirdParty and compiled
        // with the kernel (group T); their pinned commits and local patches are in the READMEs there.
        .target(name: "AudioDSP",
                exclude: ["ThirdParty/world/README.md", "ThirdParty/world/LICENSE.txt", "ThirdParty/signalsmith/README.md",
                          "ThirdParty/signalsmith/LICENSE.txt", "ThirdParty/signalsmith/signalsmith-linear/LICENSE.txt"],
                publicHeadersPath: "include",
                cxxSettings: [.headerSearchPath("ThirdParty/world/src")]),
        // 61 · Stems (group S): HTDemucs v4 ported to our own C++ (no CoreML; Accelerate BLAS on Apple, a portable
        // GEMM on Linux). The weights are a downloaded model pack (`stems-model`), never in the repository.
        .target(name: "StemsDSP", exclude: ["README.md", "LICENSES"], publicHeadersPath: "include",
                linkerSettings: [.linkedFramework("Accelerate", .when(platforms: [.iOS, .macOS]))]),
        .target(name: "MusicDomain", dependencies: ["AudioDSP", "StemsDSP"]),
        // 60 · Voice 2.0 (group G): our speech recognizer. whisper.cpp and ggml (MIT) are vendored at the pinned
        // tag in ThirdParty (README there); CPU only: no CoreML (WHISPER_USE_COREML stays undefined, the release
        // audit checks it), no Metal; Accelerate is a math library on Apple platforms. MusicDomain does not
        // depend on it; the app links it.
        .target(name: "SpeechDSP",
                exclude: ["ThirdParty/README.md", "ThirdParty/whisper.cpp/LICENSE", "ThirdParty/ggml/LICENSE",
                          "ThirdParty/ggml/src/ggml-cpu/arch"],
                publicHeadersPath: "include",
                cSettings: speechSettings.c, cxxSettings: speechSettings.cxx,
                linkerSettings: [.linkedFramework("Accelerate", .when(platforms: [.iOS, .macOS])),
                                 .linkedLibrary("pthread", .when(platforms: [.linux])), .linkedLibrary("m", .when(platforms: [.linux]))]),
        // 59: the synthetic voice corpus (group E) is test-only: not a product, so it never ships.
        .target(name: "VoiceCorpus", dependencies: ["AudioDSP"], publicHeadersPath: "include"),
        // 60: the loop generator (group R) runs in CI (`swift run LoopForge verify`); not a product, so the
        // app never links it.
        .executableTarget(name: "LoopForge", dependencies: ["MusicDomain"]),
        // 58: build-57 goldens are read and rewritten in place (#filePath), not bundled.
        .testTarget(name: "MusicDomainTests", dependencies: ["MusicDomain", "AudioDSP", "StemsDSP", "VoiceCorpus"], exclude: ["Fixtures"]),
        // 60 · Voice 2.0 (group G): commands, spoken numbers, model packs, the sung idea, the guide singer and
        // the speech gate's metrics. Weights and corpora are never committed (scripts/speech/corpus.lock.json).
        .testTarget(name: "SpeechTests", dependencies: ["SpeechDSP", "MusicDomain", "AudioDSP"], exclude: ["Fixtures"])
    ],
    cxxLanguageStandard: .cxx17
)
