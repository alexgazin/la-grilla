import Foundation

/// 59 · Launch options of the build-59 features, read once from the launch arguments and the app's
/// Info.plist. UI tests (`--uitesting`) see nothing new unless they ask: no packs
/// (`--pack-source=none`), no network source, no recorded instruments by genre for new songs.
///
/// - `--pack-source=none|local:<path>|fixture|fixture-pause|url:<base>|apple` (`PackSourceChoice`);
/// - `--pack-fixture=<fail-integrity|fail-network|low-storage|cellular|offline|update|damaged|all-states|slow>`;
/// - `--sound-defaults=59`: new songs take recorded instruments by genre under UI tests too;
/// - `--voice-fixture=<name>`, `--route-fixture=<bluetooth|wired|speaker>`, `--claude-stub` (groups F, D).
public struct Build59Launch: Equatable, Sendable {
    public var packSource: PackSourceChoice
    public var packFixture: PackFixtureScript?
    /// New songs may take recorded instruments by genre (with Settings › "Recorded instruments by genre").
    public var genreInstruments: Bool
    public var voiceFixture: String?
    public var routeFixture: String?
    public var claudeStub: Bool
    public var uiTesting: Bool

    /// `assetPacks`: the build has Background Assets (`GRILLA_ASSET_PACKS`, Info.plist
    /// `BAHasManagedAssetPacks`). `packBaseURL`: Info.plist `GrillaPackBaseURL`.
    public init(arguments: [String], assetPacks: Bool = false, packBaseURL: String? = nil) {
        uiTesting = arguments.contains("--uitesting")
        packSource = PackSourceChoice.parse(arguments: arguments, assetPacks: assetPacks, baseURL: packBaseURL)
        packFixture = PackFixtureScript.parse(arguments: arguments)
        genreInstruments = !uiTesting || PackSourceChoice.value(of: "--sound-defaults", in: arguments) == "59"
        voiceFixture = PackSourceChoice.value(of: "--voice-fixture", in: arguments)
        routeFixture = PackSourceChoice.value(of: "--route-fixture", in: arguments)
        claudeStub = arguments.contains("--claude-stub")
    }

    /// The options of this process, from `ProcessInfo` and the main bundle's Info.plist.
    public static let current: Build59Launch = {
        let info = Bundle.main.infoDictionary ?? [:]
        let assetPacks = (info["BAHasManagedAssetPacks"] as? Bool) == true
        return Build59Launch(arguments: ProcessInfo.processInfo.arguments, assetPacks: assetPacks,
                             packBaseURL: info[PackSourceChoice.infoKey] as? String)
    }()
}
