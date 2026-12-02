import Foundation

/// 61 · Launch options of the build-61 features (BUILD61_DESIGN §12, architect B), read once from the launch
/// arguments. Step 0 only parses them; the groups act on them. UI tests (`--uitesting`) see nothing new unless they
/// ask: no stems fixture (the real model state), no room, no plug-in fixture, no mastering fixture, motion as the
/// system has it.
///
/// - `--stems-model=<none|installed|downloading>`: the stems model pack's state (group T);
/// - `--stems-fixture=<ready|slow|vocals-lyrics|protected|too-short|no-space|oom|long-140-bars|instrumental|no-tempo>`:
///   separation is replaced by ready stems from the fixture, at the fixture's speed (groups T, P);
/// - `--room-transport=loopback`: the room runs in-process with a bot participant, no network (group J);
/// - `--room-fixture=<denied|peer-bot-join|host-nearby|peer-bot-edits|peer-bot-conflict|drop-rejoin|full|version-mismatch>`
///   (group J);
/// - `--auv3-fixture=<apple-sampler|missing|crash|latency-42ms>` (group U);
/// - `--master-fixture=<quiet|loud|wide-phase|silent>` (group M);
/// - `--reduce-motion`: a QA switch like `--large-type`: every new motion takes its Reduce Motion form;
/// - `--feature-level=simple`: the Simple interface level for the screens that read it (group M's tests).
/// The earlier ones stay where they are: `--pack-source`, `--voice-fixture`, `--route-fixture` (`Build59Launch`),
/// `--show-welcome`, `--large-type`, `--claude-stub`.
public struct Build61Launch: Equatable, Sendable {
    public var uiTesting: Bool
    public var stemsModel: String?
    public var stemsFixture: String?
    /// The room's transport: "loopback" under UI tests that ask for it, nil = Network.framework.
    public var roomTransport: String?
    public var roomFixture: String?
    public var auv3Fixture: String?
    public var masterFixture: String?
    public var reduceMotion: Bool
    /// "simple" or nil (the musician's own level).
    public var featureLevel: String?

    public init(arguments: [String]) {
        func value(_ name: String) -> String? { PackSourceChoice.value(of: name, in: arguments) }
        uiTesting = arguments.contains("--uitesting")
        stemsModel = value("--stems-model")
        stemsFixture = value("--stems-fixture")
        roomTransport = value("--room-transport")
        roomFixture = value("--room-fixture")
        auv3Fixture = value("--auv3-fixture")
        masterFixture = value("--master-fixture")
        reduceMotion = arguments.contains("--reduce-motion")
        featureLevel = value("--feature-level")
    }

    /// The room is in-process (loopback with a bot) instead of on the network.
    public var roomIsLoopback: Bool { roomTransport == "loopback" }

    /// The plug-in latency the fixture reports in milliseconds: "latency-42ms" → 42; nil for the other fixtures.
    public var auv3LatencyMilliseconds: Double? {
        guard let fixture = auv3Fixture, fixture.hasPrefix("latency-"), fixture.hasSuffix("ms") else { return nil }
        let number = fixture.dropFirst("latency-".count).dropLast(2)
        guard let value = Double(number), value.isFinite, value >= 0 else { return nil }
        return value
    }

    /// Bars of the long-song stems fixture ("long-140-bars" → 140); nil for the others.
    public var stemsFixtureBars: Int? {
        guard let fixture = stemsFixture, fixture.hasPrefix("long-"), fixture.hasSuffix("-bars") else { return nil }
        return Int(fixture.dropFirst("long-".count).dropLast("-bars".count))
    }

    /// The options of this process.
    public static let current = Build61Launch(arguments: ProcessInfo.processInfo.arguments)
}
