import Foundation

/// 60 · Launch options of the build-60 features (design §16, architect B4), read once from the launch
/// arguments. Step 0 only parses them; the groups act on them. UI tests (`--uitesting`) see nothing new
/// unless they ask: no session players on new songs, the full loop library, the real network.
///
/// - `--audio-fixture=<take|takes-loop-4|tracks-8|long-9m|low-storage|studio-off|cpu>`: a song with an
///   audio track and takes of that shape (group A);
/// - `--mic-fixture=<corpus id>`: a synthetic voice from the corpus instead of the microphone (group A);
/// - `--route-fixture=usb-stereo`: next to 59's `bluetooth|wired|speaker` (`Build59Launch.routeFixture`);
/// - `--vocal-fixture=<off-key|drift|vibrato|handpan-kurd|no-chords|lyrics|silence|noisy|polyphonic>`: a
///   take analysis without a microphone (group H);
/// - `--latency-fixture=<speaker-23|wired-9|noisy|silent|spread|mic-denied|xruns>` or a number of
///   milliseconds: a latency measurement without the loop (group L);
/// - `--claude-fixture` (and 59's `--claude-stub`): fixture plans for "Whole song";
///   `--claude-stub-fail=<lyrics|step-2>`: that step fails (group C);
/// - `--network-fixture=offline`: as if there were no network (group C);
/// - `--loops-fixture=small`: 12 loops instead of the library (group R);
/// - `--players-defaults=60`: new songs start with session players (manager decision D8 keeps them off
///   by default, so older UI tests see classic backing) (group R).
/// - `--speech-fixture=<text>`: the recognizer's output instead of the microphone and the model (push-to-talk
///   and hands-free get it as the phrase; partial text word by word every 0.3 s); empty = nothing heard;
///   `--speech-pack=<none|fast|accurate|downloading|damaged>`: the model pack's state (UI tests default to
///   `fast`); `--speech-error=<mic-denied|noisy>`; `--speech-hands-free`: hands-free on (off by default, so
///   older tests hear no commands) (group G).
public struct Build60Launch: Equatable, Sendable {
    public var uiTesting: Bool
    public var audioFixture: String?
    public var micFixture: String?
    public var routeFixture: String?
    public var vocalFixture: String?
    public var latencyFixture: String?
    public var claudeFixture: Bool
    public var claudeFailure: String?
    public var offline: Bool
    public var loopsFixture: String?
    /// New songs start with session players (`--players-defaults=60`); otherwise classic (D8).
    public var playersOnNewSongs: Bool
    /// 60 · Voice 2.0 (group G): the stubbed recognizer output ("" = nothing heard), the model pack state, a
    /// listening error and hands-free.
    public var speechFixture: String?
    public var speechPack: String?
    public var speechError: String?
    /// 84 · `--speech-slowly`: three seconds between the stand-in's words, so that a slow machine still sees the strip.
    public var speechSlowly: Bool
    public var speechHandsFree: Bool

    public init(arguments: [String]) {
        func value(_ name: String) -> String? { PackSourceChoice.value(of: name, in: arguments) }
        uiTesting = arguments.contains("--uitesting")
        audioFixture = value("--audio-fixture")
        micFixture = value("--mic-fixture")
        routeFixture = value("--route-fixture")
        vocalFixture = value("--vocal-fixture")
        latencyFixture = value("--latency-fixture")
        claudeFixture = arguments.contains("--claude-fixture") || arguments.contains("--claude-stub")
        claudeFailure = value("--claude-stub-fail")
        offline = value("--network-fixture") == "offline"
        loopsFixture = value("--loops-fixture")
        playersOnNewSongs = value("--players-defaults") == "60"
        speechFixture = value("--speech-fixture")
        speechPack = value("--speech-pack") ?? (uiTesting ? "fast" : nil)
        speechError = value("--speech-error")
        speechHandsFree = arguments.contains("--speech-hands-free")
        speechSlowly = arguments.contains("--speech-slowly")
    }

    /// The fixture's round trip in milliseconds: "speaker-23" → 23, "12.7" → 12.7; nil for the named
    /// failures (noisy, silent, spread, mic-denied, xruns).
    public var latencyMilliseconds: Double? {
        guard let fixture = latencyFixture else { return nil }
        let number = fixture.split(separator: "-").last.map(String.init) ?? fixture
        guard let value = Double(number), value.isFinite, value >= 0 else { return nil }
        return value
    }

    /// The options of this process.
    public static let current = Build60Launch(arguments: ProcessInfo.processInfo.arguments)
}
