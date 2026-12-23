import AVFoundation
import MusicDomain
import SwiftUI
import UIKit

// MARK: - 61 · AUv3 instruments live: the screens (BUILD61_DESIGN §3; group U owns this file)
//
// - `PluginNotices`: the studio banners (§3.6, §3.8): a plug-in missing on this iPhone (frozen sound or stand-in, Find
//   in the App Store, Not now), one that stopped responding (Restart), one the iPhone paused (Audio settings).
// - `PluginExportNotice`: "The Bass track will use a stand-in" above the export's main action.
// - `PluginSoundSection`: the track's Sound sheet with a plug-in (§3.2, §3.7, §3.8): the card, latency, the screen,
//   Change, Remove, "Keep the plugin's sound in the song" and "Update".
// - `PluginScreen` 2.0 (§3.3): the plug-in's own view above a keyboard in a bottom `safeAreaBar`, so the view moves up
//   instead of being covered; Done, the keyboard switch and the "…" menu (presets, keep the sound, restart).
// - `PluginLatencyDetail` (§3.5), `PluginFamilyTile` and `PluginFamilyPage` (§3.1), `PluginTracksSection` (PluginsView
//   2.0) and `PluginSettingsToggle` (§7).
// No glass here except the floating Use action (the browser's bar); the keyboard is an instrument and stays matte.

// MARK: Shared pieces

/// Whether the build-61 plug-in entries show: always for people, and under UI tests only when a test asks for them
/// (`--auv3-fixture`), so older tests see nothing new.
enum PluginUI {
    static var visible: Bool { !Build61Launch.current.uiTesting || Build61Launch.current.auv3Fixture != nil }

    /// "5.3" in the person's language.
    static func milliseconds(_ value: Double) -> String { PluginLatency.text(value) }

    /// The built-in sound the track keeps as its stand-in ("Synth Bass").
    static func standIn(_ track: Track) -> String { TrackSoundNames.builtIn(track) }

    /// App Store search for the plug-in's name.
    static func storeSearch(_ plugin: PluginReference) -> URL? {
        var parts = URLComponents(string: "https://apps.apple.com/search")
        parts?.queryItems = [URLQueryItem(name: "term", value: plugin.name)]
        return parts?.url
    }

    /// The frozen sound's size estimate (stereo Int24 at 48 kHz): "≈ 9 MB".
    static func freezeSize(_ project: Project) -> String {
        let bytes = Int64(PluginInstrumentEditing.freezeSeconds(project) * 48_000 * 6)
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// A notice with identified actions (LuzNotice's look; the UI tests tap these by id).
struct PluginBanner: View {
    let kind: LuzNotice.Kind
    var symbol: String = "puzzlepiece.extension"
    let text: String
    var actions: [(title: String, id: String, run: () -> Void)] = []

    private var accent: Color { kind == .danger ? .record : kind == .info ? .mint : .studioText }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol).foregroundStyle(accent).accessibilityHidden(true)
                Text(verbatim: text).font(.callout).foregroundStyle(Color.studioText).frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !actions.isEmpty {
                HStack(spacing: 4) {
                    Spacer(minLength: 0)
                    ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                        Button { action.run() } label: { Text(verbatim: action.title) }
                            .font(StudioTypography.action).foregroundStyle(Color.mint)
                            .frame(minWidth: 44, minHeight: 44).buttonStyle(StudioQuietButtonStyle())
                            .accessibilityIdentifier(action.id)
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .overlay(alignment: .leading) { Capsule().fill(accent).frame(width: 3).padding(.vertical, 8) }
        .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(Color.outline.opacity(0.7), lineWidth: 0.75) }
        .accessibilityElement(children: .contain)
    }
}

// MARK: Studio banners (§3.6, §3.8)

/// "“Model D” (Moog) isn't installed…", "stopped responding" [Restart], "can't keep up" [Audio settings].
struct PluginNotices: View {
    let session: Session
    @State private var host = PluginInstrumentHost.shared
    @State private var showNames = false
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let song = session.project
        let missing = host.missing(song, hasRecording: { id in session.audio.hasTake(id) })
        let crashed = song.tracks.filter { track in host.phase(track.id) == .crashed }
        let paused = song.tracks.contains { track in host.phase(track.id) == .overloaded }
        VStack(spacing: 6) {
            if !missing.isEmpty { missingBanner(missing) }
            ForEach(crashed) { track in crashBanner(track) }
            if paused { overloadBanner }
        }
        .padding(.horizontal, 8)
        .padding(.top, missing.isEmpty && crashed.isEmpty && !paused ? 0 : 6)
        .animation(reduceMotion ? nil : Luz.Motion.morph, value: missing.map(\.trackID) + crashed.map(\.id))
        .alert(Text(verbatim: PluginCopy.text("Which ones?")), isPresented: $showNames) {
            Button("OK") {}
        } message: {
            Text(verbatim: missing.map { entry in entry.plugin.title }.joined(separator: "\n"))
        }
    }

    private func missingBanner(_ missing: [PluginInstrumentEditing.Absent]) -> some View {
        let text: String
        var actions: [(title: String, id: String, run: () -> Void)] = []
        if missing.count > 1 {
            text = PluginCopy.format("%@ plugins aren't installed; the tracks play similar built-in sounds.", String(missing.count))
            actions.append((PluginCopy.text("Which ones?"), "studio.plugin-missing.which", { showNames = true }))
        } else {
            let entry = missing[0]
            let track = session.project.tracks.first { candidate in candidate.id == entry.trackID }
            text = entry.frozen
                ? PluginCopy.format("“%@” (%@) isn't installed. The %@ track plays the plugin's saved sound; you can edit notes, and the sound updates where the plugin is installed.",
                                    entry.plugin.name, entry.plugin.maker, entry.trackName)
                : PluginCopy.format("“%@” (%@) isn't installed. The %@ track plays a similar built-in sound, %@.",
                                    entry.plugin.name, entry.plugin.maker, entry.trackName, track.map { value in PluginUI.standIn(value) } ?? "")
            if let url = PluginUI.storeSearch(entry.plugin) {
                actions.append((PluginCopy.text("Find in the App Store"), "studio.plugin-missing.store", { openURL(url) }))
            }
        }
        let ids = missing.map(\.trackID)
        actions.append((PluginCopy.text("Not now"), "studio.plugin-missing.later", { host.dismissedMissing.formUnion(ids) }))
        return PluginBanner(kind: .caution, text: text, actions: actions)
            .accessibilityIdentifier("studio.plugin-missing")
            .transition(Luz.Transition.drop(reduceMotion))
    }

    private func crashBanner(_ track: Track) -> some View {
        let name = track.instrumentPlugin?.name ?? ""
        return PluginBanner(kind: .caution, symbol: "exclamationmark.triangle",
                            text: PluginCopy.format("“%@” stopped responding. The %@ track is silent; the song plays on.", name, track.displayName),
                            actions: [(PluginCopy.text("Restart"), "studio.plugin-crashed.restart", { host.restart(track.id) })])
            .accessibilityIdentifier("studio.plugin-crashed")
            .transition(Luz.Transition.drop(reduceMotion))
    }

    private var overloadBanner: some View {
        PluginBanner(kind: .caution, symbol: "gauge.with.dots.needle.67percent",
                     text: PluginCopy.text("The plugin can't keep up, so the iPhone paused it. Try a bigger buffer."),
                     actions: [(PluginCopy.text("Audio settings"), "studio.plugin-overload.settings", { session.presentEditor(.settings) })])
            .accessibilityIdentifier("studio.plugin-overload")
            .transition(Luz.Transition.drop(reduceMotion))
    }
}

// MARK: Export (§3.6)

/// Above the export's main action: tracks whose plug-in is not on this iPhone export with a stand-in.
struct PluginExportNotice: View {
    let session: Session
    let audio: Bool

    var body: some View {
        let song = session.project
        let absent = audio ? PluginInstrumentEditing.absent(song, installed: PluginCatalog.installedKeys(song.tracks.compactMap(\.instrumentPlugin)),
                                                            hasRecording: { id in session.audio.hasTake(id) }).filter { entry in !entry.frozen } : []
        if !absent.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(absent) { entry in
                    LuzNotice(kind: .info, symbol: "puzzlepiece.extension",
                              text: LocalizedStringKey(PluginCopy.format("The %@ track will use a stand-in: “%@” isn't on this iPhone.", entry.trackName, entry.plugin.name)))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("export.plugin-missing")
        }
    }
}

// MARK: The track's Sound with a plug-in (§3.2, §3.7, §3.8)

struct PluginSoundSection: View {
    @Bindable var session: Session
    let trackID: UUID
    let enabled: Bool
    let change: () -> Void
    @State private var host = PluginInstrumentHost.shared
    @State private var screen = false
    @State private var latency = false
    /// 84: the song as the plug-in's own screen left it. The Sound sheet takes every later song for a change from outside and disables
    /// what it holds; the settings kept by that screen, closed or swiped down, are none.
    @State private var keptRevision: Int?

    private var track: Track? { session.project.tracks.first { candidate in candidate.id == trackID } }
    private var usable: Bool {
        enabled || (keptRevision == session.project.revision && !session.performance.contextActive && !session.recording && !session.armed)
    }
    private func browse() { keptRevision = nil; change() }

    var body: some View {
        if let track, let plugin = track.instrumentPlugin {
            VStack(alignment: .leading, spacing: 12) {
                card(track, plugin)
                state(track, plugin)
                buttons(track)
                PluginFreezeRow(session: session, trackID: trackID, enabled: usable)
                advice
            }
            .sheet(isPresented: $screen) {
                PluginScreen(session: session, trackID: trackID, kept: { before in
                    if enabled || keptRevision == before { keptRevision = session.project.revision }
                })
            }
        }
    }

    private func card(_ track: Track, _ plugin: PluginReference) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // The card names what plays (id and value kept from 59's instrument card); it opens the plug-in browser.
            Button { browse() } label: {
                HStack(spacing: 12) {
                    LuzArtTile(asset: "family-plugins", symbol: "puzzlepiece.extension", shape: RoundedRectangle(cornerRadius: 10, style: .continuous), side: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: plugin.name).font(.headline).foregroundStyle(Color.studioText).lineLimit(2)
                        TierBadge(text: PluginCopy.format("Plugin · %@", plugin.maker.isEmpty ? "AUv3" : plugin.maker))
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.card)).disabled(!usable)
            .accessibilityLabel(Text(verbatim: plugin.title))
            .accessibilityValue(Text(verbatim: plugin.name))
            .accessibilityIdentifier("sound.banks")
            Button { latency = true } label: {
                Text(verbatim: PluginCopy.format("Latency %@ ms · compensated", PluginUI.milliseconds(host.pluginMilliseconds(trackID, sampleRate: session.audio.sampleRate))))
                    .font(.caption).foregroundStyle(Color.muted).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sound.plugin.latency")
            .popover(isPresented: $latency) {
                PluginLatencyDetail(session: session, trackID: trackID).presentationCompactAdaptation(.popover)
            }
        }
        .padding(12)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(Color.outline.opacity(0.75), lineWidth: 0.5) }
    }

    @ViewBuilder private func state(_ track: Track, _ plugin: PluginReference) -> some View {
        switch host.phase(trackID) {
        case .loading?:
            HStack(spacing: 8) { ProgressView(); Text(verbatim: PluginCopy.text("Loading the plugin…")).font(.callout).foregroundStyle(Color.muted) }
                .accessibilityElement(children: .combine).accessibilityIdentifier("sound.plugin.loading")
        case .failed?, .crashed?:
            PluginBanner(kind: .danger, symbol: "exclamationmark.circle", text: PluginCopy.text("The plugin didn't open; the track plays a similar built-in sound."),
                         actions: [(PluginCopy.text("Try again"), "sound.plugin.error.retry", { host.restart(trackID) })])
                .accessibilityIdentifier("sound.plugin.error")
        case .outdated?:
            PluginBanner(kind: .caution, text: PluginCopy.text("This plugin needs an update.")).accessibilityIdentifier("sound.plugin.outdated")
        case .unavailable?:
            PluginBanner(kind: .info, text: PluginCopy.text("This plugin can't play live right now; the track plays its built-in sound."))
                .accessibilityIdentifier("sound.plugin.unavailable")
        case .missing?:
            PluginBanner(kind: .caution, text: PluginCopy.format("“%@” (%@) isn't installed. The %@ track plays a similar built-in sound, %@.",
                                                                 plugin.name, plugin.maker, track.displayName, PluginUI.standIn(track)))
        case .engineMix?:
            Text(verbatim: PluginCopy.text("Plays through the simple mix on this iPhone: volume and pan only."))
                .font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("sound.plugin.engine-mix")
        case .live?, .overloaded?, nil:
            EmptyView()
        }
    }

    private func buttons(_ track: Track) -> some View {
        HStack(spacing: 8) {
            Button { screen = true } label: { Text(verbatim: PluginCopy.text("Plugin screen")) }
                .buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("sound.plugin.open")
            Button { browse() } label: { Text(verbatim: PluginCopy.text("Change")) }
                .buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("sound.plugin.change")
            Button { session.removeInstrumentPlugin(trackID) } label: { Text(verbatim: PluginCopy.text("Remove plugin")) }
                .buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("sound.plugin.remove")
        }
        .disabled(!usable)
    }

    @ViewBuilder private var advice: some View {
        let count = session.project.hostedTrackIndices.count, best = PluginInstrumentEditing.recommendedTracks(machine: LowLatencyController.modelIdentifier)
        if count > best {
            Text(verbatim: PluginCopy.format("This iPhone plays %@ plug-in tracks best; more may stutter.", String(best)))
                .font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("sound.plugin.advice")
        }
    }
}

/// "Keep the plugin's sound in the song" with its size, the progress while it renders, and "Update" after edits.
struct PluginFreezeRow: View {
    @Bindable var session: Session
    let trackID: UUID
    let enabled: Bool
    @State private var host = PluginInstrumentHost.shared

    var body: some View {
        let state = PluginInstrumentEditing.freezeState(session.project, track: trackID)
        let progress = host.freezing[trackID]
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { state != .none || progress != nil }, set: { on in toggle(on) })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: PluginCopy.text("Keep the plugin's sound in the song")).font(.body)
                    Text(verbatim: PluginCopy.format("So the song sounds the same where the plugin isn't installed: another iPhone, a room, an export. ≈ %@.",
                                                     PluginUI.freezeSize(session.project)))
                        .font(.caption).foregroundStyle(Color.muted)
                }
            }
            .tint(.mint).disabled(!enabled || progress != nil)
            .accessibilityIdentifier("sound.plugin.freeze")
            if let progress {
                ProgressView(value: progress).tint(.mint).accessibilityIdentifier("sound.plugin.freeze.progress")
            } else if state == .stale {
                Button { refresh() } label: {
                    Label { Text(verbatim: PluginCopy.text("The sound is out of date after edits · Update")) } icon: { Image(systemName: "arrow.clockwise") }
                        .font(.callout).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.plain).foregroundStyle(Color.mint).disabled(!enabled)
                .accessibilityIdentifier("sound.plugin.freeze.refresh")
            }
        }
    }

    private func toggle(_ on: Bool) {
        if on { refresh() } else { session.unfreezePlugin(trackID) }
    }

    private func refresh() {
        let id = trackID
        Task { @MainActor in await session.freezePlugin(id) }
    }
}

// MARK: Latency (§3.5)

struct PluginLatencyDetail: View {
    let session: Session
    let trackID: UUID
    @State private var host = PluginInstrumentHost.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let latency = PluginLatency(pluginMilliseconds: host.pluginMilliseconds(trackID, sampleRate: session.audio.sampleRate),
                                    deviceMilliseconds: host.deviceMilliseconds(), measuredMilliseconds: session.routeLatency[session.currentRouteKey])
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: PluginCopy.format("Plugin %@ ms + iPhone audio %@ ms = %@ ms", PluginUI.milliseconds(latency.pluginMilliseconds),
                                             PluginUI.milliseconds(latency.deviceMilliseconds), PluginUI.milliseconds(latency.totalMilliseconds)))
                .font(.callout.weight(.semibold))
            verdict(latency)
            measured(latency)
            Text(verbatim: PluginCopy.text("Recorded notes are shifted by this latency, so they land on the beat.")).font(.caption).foregroundStyle(Color.muted)
            if session.audio.wirelessOutput {
                Text(verbatim: PluginCopy.text("Bluetooth adds another 150–250 ms.")).font(.caption).foregroundStyle(Color.muted)
            }
            LowLatencySettingsToggle()
        }
        .padding(16)
        // 84: one width for measuring and for drawing. A popover asks for the size without a width; with only an upper limit
        // the height came from texts on one line, and the wrapped ones lost their first line and the switch at the end.
        .frame(width: 320, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plugin.latency.detail")
    }

    @ViewBuilder private func verdict(_ latency: PluginLatency) -> some View {
        switch latency.verdict {
        case .good: Text(verbatim: PluginCopy.text("good for playing live")).font(.callout).foregroundStyle(Color.mint)
        case .noticeable: Text(verbatim: PluginCopy.text("noticeable on fast parts")).font(.callout).foregroundStyle(Color.studioText)
        case .hard:
            LuzNotice(kind: .caution, text: LocalizedStringKey(PluginCopy.format("The plugin adds %@ ms, which makes live playing hard. Record notes and listen back; the latency is compensated.",
                                                                                 PluginUI.milliseconds(latency.totalMilliseconds))))
        }
    }

    @ViewBuilder private func measured(_ latency: PluginLatency) -> some View {
        if let value = latency.measuredMilliseconds {
            Text(verbatim: PluginCopy.format("Touch → sound ≈ %@ ms (measured in the Latency lab)", PluginUI.milliseconds(value + latency.pluginMilliseconds)))
                .font(.caption).foregroundStyle(Color.muted)
        } else {
            Button {
                dismiss()
                LatencyLabRoute.open(session)
            } label: {
                Text(verbatim: PluginCopy.text("Touch → sound not measured · Measure ›")).font(.caption).frame(minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.plain).foregroundStyle(Color.mint)
        }
    }
}

// MARK: The plug-in screen 2.0 (§3.3)

/// The plug-in's own screen. With a track (an instrument plug-in), a keyboard sits under it in a bottom `safeAreaBar`,
/// so the plug-in's view moves up instead of being covered; Done keeps its settings in the song as one edit. Without
/// one (an effect after the mix, the 54 bounce's instrument), Done hands the settings to `save`.
struct PluginScreen: View {
    private let session: Session?
    private let trackID: UUID?
    private let fixedUnit: AVAudioUnit?
    private let fixedTitle: String?
    private let save: ((Data?) -> Void)?
    private let kept: ((Int) -> Void)?
    @State private var model = PluginViewModel()
    @State private var keys = true
    @State private var octave = 4
    @State private var latency = false
    @State private var closed = false
    @State private var host = PluginInstrumentHost.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSize

    /// An instrument plug-in on a track (the live unit). `kept` hears that its settings went into the song, with the revision before.
    init(session: Session, trackID: UUID, kept: ((Int) -> Void)? = nil) {
        self.session = session; self.trackID = trackID; fixedUnit = nil; fixedTitle = nil; save = nil; self.kept = kept
    }
    /// A unit without a track (master effects, the 54 bounce).
    init(unit: AVAudioUnit, title: String, save: @escaping (Data?) -> Void) {
        session = nil; trackID = nil; fixedUnit = unit; fixedTitle = title; self.save = save; kept = nil
    }

    private var track: Track? { trackID.flatMap { id in session?.project.tracks.first { candidate in candidate.id == id } } }
    private var unit: AVAudioUnit? { fixedUnit ?? trackID.flatMap { id in host.unit(for: id) } }
    private var title: String { fixedTitle ?? track?.instrumentPlugin?.name ?? PluginCopy.text("Plugin screen") }
    private var landscape: Bool { verticalSize == .compact }
    private var showsKeyboard: Bool { track != nil && keys }

    var body: some View {
        NavigationStack {
            stage
                .background(Color.ink)
                .safeAreaBar(edge: .bottom, spacing: 0) {
                    if showsKeyboard && !landscape { keyboardBar(octaves: 2).transition(reduceMotion ? .identity : .move(edge: .bottom)) }
                }
                .animation(reduceMotion ? nil : Luz.Motion.morph, value: showsKeyboard)
                .navigationTitle(Text(verbatim: title)).navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
        }
        .presentationDetents([.large])
        .luzSheet(.content)
        .task(id: unit.map { value in ObjectIdentifier(value) }) { model.load(unit) }
        // 84: swiped down, the screen keeps the plug-in's settings as Close does.
        .onDisappear { if !closed { keep() } }
    }

    @ViewBuilder private var stage: some View {
        if landscape && showsKeyboard {
            HStack(spacing: 0) {
                pluginArea
                keyboardBar(octaves: 1).frame(width: 220)
            }
        } else {
            pluginArea
        }
    }

    private var pluginArea: some View {
        GeometryReader { whole in
            VStack(spacing: 8) {
                if let preferred = model.preferredSize, preferred.width > whole.size.width + 1 {
                    LuzNotice(kind: .info, symbol: "rotate.right", text: LocalizedStringKey(PluginCopy.text("The plugin's screen is wider; turn your iPhone.")))
                        .padding(.horizontal, 12).accessibilityIdentifier("plugin.rotate-hint")
                }
                // 84: measured below the notice. The plug-in gets what is left; with the whole height its lower edge went under the keyboard.
                GeometryReader { rest in pluginView(in: rest.size) }
            }
            .frame(width: whole.size.width, height: whole.size.height, alignment: .top)
        }
    }

    @ViewBuilder private func pluginView(in size: CGSize) -> some View {
        if let controller = model.controller {
            // One point is the line for VoiceOver above it.
            let fitted = model.fitted(in: CGSize(width: size.width, height: max(1, size.height - 1)))
            VStack(spacing: 0) {
                // VoiceOver hears this before the plug-in's own view, which we do not control (design §9).
                Color.clear.frame(height: 1)
                    .accessibilityElement().accessibilityLabel(Text(verbatim: PluginCopy.format("“%@” plugin screen. Accessibility depends on the plugin; you can play from the keyboard below.", title)))
                HostedController(controller: controller)
                    .frame(width: fitted.width, height: fitted.height)
                    .accessibilityIdentifier("plugin.view")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if model.noScreen {
            Text(verbatim: PluginCopy.text("This plugin has no screen of its own; its sound works."))
                .font(.callout).foregroundStyle(Color.muted).multilineTextAlignment(.center).padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("plugin.no-screen")
        } else if unit == nil, let trackID, let phase = host.phase(trackID), phase != .loading {
            PluginScreenStatus(session: session, trackID: trackID, phase: phase)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityIdentifier("plugin.loading")
        }
    }

    private func keyboardBar(octaves: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { latency = true } label: {
                    Text(verbatim: PluginCopy.format("Latency %@ ms · compensated when recording", latencyText))
                        .font(.caption).foregroundStyle(Color.muted).lineLimit(2).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("plugin.latency")
                .popover(isPresented: $latency) {
                    if let session, let trackID { PluginLatencyDetail(session: session, trackID: trackID).presentationCompactAdaptation(.popover) }
                }
                Button { octave = max(1, octave - 1) } label: { Image(systemName: "minus").frame(width: 44, height: 44) }
                    .buttonStyle(StudioQuietButtonStyle()).accessibilityLabel(Text(verbatim: PluginCopy.text("Octave −"))).accessibilityIdentifier("plugin.octave-down")
                Button { octave = min(8, octave + 1) } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                    .buttonStyle(StudioQuietButtonStyle()).accessibilityLabel(Text(verbatim: PluginCopy.text("Octave +"))).accessibilityIdentifier("plugin.octave-up")
            }
            .padding(.horizontal, 12)
            PluginKeys(low: octave * 12, octaves: octaves, color: track.map { value in Color.track(value) } ?? .mint) { pitch, down in play(pitch, down: down) }
                .frame(height: landscape ? nil : 96)
                .padding(.horizontal, 8).padding(.bottom, 8)
        }
        .background(Color.panel)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plugin.keyboard")
    }

    private var latencyText: String {
        guard let session, let trackID else { return "0" }
        return PluginUI.milliseconds(host.pluginMilliseconds(trackID, sampleRate: session.audio.sampleRate))
    }

    /// The keys play the track live: through its slot when the plug-in is live, else its stand-in.
    private func play(_ pitch: Int, down: Bool) {
        guard let session, let trackID, let index = session.project.tracks.firstIndex(where: { candidate in candidate.id == trackID }) else { return }
        _ = session.midi.playKey(pitch, down: down, track: session.project.tracks[index], index: index)
    }

    /// 66 · HIG Sheets and Toolbars: the plug-in's sound changes as you play with it, so nothing waits for a
    /// confirmation: one Close on the leading side keeps the plug-in's state in the song. Keyboard and More are
    /// symbols, one group on the trailing side.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { SheetCloseButton(id: "plugin.close") { finish() } }
        if track != nil {
            ToolbarItem(placement: .primaryAction) {
                Button { keys.toggle() } label: { Image(systemName: "pianokeys") }
                    .accessibilityLabel(Text(verbatim: PluginCopy.text("Keyboard")))
                    .accessibilityAddTraits(keys ? .isSelected : [])
                    .accessibilityIdentifier("plugin.keys")
            }
            ToolbarItem(placement: .topBarTrailing) { moreMenu }
        }
    }

    private var moreMenu: some View {
        Menu {
            let presets = unit?.auAudioUnit.factoryPresets ?? []
            if !presets.isEmpty {
                Menu {
                    ForEach(Array(presets.enumerated()), id: \.offset) { _, preset in
                        Button { unit?.auAudioUnit.currentPreset = preset } label: { Text(verbatim: preset.name) }
                    }
                } label: { Text(verbatim: PluginCopy.text("Plugin presets ›")) }
                .accessibilityIdentifier("plugin.presets")
            }
            if let session, let trackID {
                Button {
                    if PluginInstrumentEditing.freezeState(session.project, track: trackID) == .none { Task { @MainActor in await session.freezePlugin(trackID) } }
                    else { session.unfreezePlugin(trackID) }
                } label: {
                    Label { Text(verbatim: PluginCopy.text("Keep the sound in the song")) } icon: {
                        Image(systemName: PluginInstrumentEditing.freezeState(session.project, track: trackID) == .none ? "snowflake" : "checkmark")
                    }
                }
                Button { host.restart(trackID) } label: { Text(verbatim: PluginCopy.text("Restart plugin")) }
                    .accessibilityIdentifier("plugin.restart")
            }
        } label: {
            Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(Text(verbatim: PluginCopy.text("More")))
        .accessibilityIdentifier("plugin.more")
    }

    /// The plug-in's settings go into the song.
    private func keep() {
        if let save, let unit = fixedUnit { save(PluginHost.state(of: unit)) }
        else if let session, let trackID {
            let before = session.project.revision
            session.saveInstrumentPluginState(trackID)
            if session.project.revision != before { kept?(before) }
        }
    }

    private func finish() {
        keep()
        closed = true
        dismiss()
    }
}

/// The plug-in screen when the unit is not there: missing, not opened, stopped, paused, or not live here.
private struct PluginScreenStatus: View {
    let session: Session?
    let trackID: UUID
    let phase: PluginInstrumentHost.Phase

    var body: some View {
        VStack(spacing: 12) {
            Text(verbatim: message).font(.callout).foregroundStyle(Color.muted).multilineTextAlignment(.center)
            if phase == .failed || phase == .crashed || phase == .overloaded {
                Button { PluginInstrumentHost.shared.restart(trackID) } label: { Text(verbatim: PluginCopy.text("Try again")) }
                    .buttonStyle(StudioActionStyle(prominent: false)).frame(maxWidth: 240)
            }
        }
        .padding(24)
    }

    private var message: String {
        switch phase {
        case .missing, .failed: PluginCopy.text("The plugin didn't open; the track plays a similar built-in sound.")
        case .outdated: PluginCopy.text("This plugin needs an update.")
        case .overloaded: PluginCopy.text("The plugin can't keep up, so the iPhone paused it. Try a bigger buffer.")
        case .crashed:
            PluginCopy.format("“%@” stopped responding. The %@ track is silent; the song plays on.",
                              session?.project.tracks.first { track in track.id == trackID }?.instrumentPlugin?.name ?? "",
                              session?.project.tracks.first { track in track.id == trackID }?.displayName ?? "")
        case .unavailable, .loading, .live, .engineMix: PluginCopy.text("This plugin can't play live right now; the track plays its built-in sound.")
        }
    }
}

/// A compact keyboard for the plug-in screen: two octaves (one in landscape), keys lit in the track's colour while
/// held; each key is one accessibility element that plays a short note.
struct PluginKeys: View {
    let low: Int
    let octaves: Int
    let color: Color
    let play: (Int, Bool) -> Void
    @State private var held: Set<Int> = []

    private static let whiteSteps = [0, 2, 4, 5, 7, 9, 11]
    private static let blackSteps: [(after: Int, step: Int)] = [(0, 1), (1, 3), (3, 6), (4, 8), (5, 10)]

    var body: some View {
        GeometryReader { proxy in
            let whites = octaves * 7
            let width = proxy.size.width / CGFloat(max(1, whites))
            ZStack(alignment: .topLeading) {
                HStack(spacing: 1) {
                    ForEach(0..<whites, id: \.self) { index in
                        key(pitch: low + (index / 7) * 12 + Self.whiteSteps[index % 7], black: false)
                    }
                }
                ForEach(0..<(octaves * 5), id: \.self) { index in
                    let octave = index / 5, black = Self.blackSteps[index % 5]
                    key(pitch: low + octave * 12 + black.step, black: true)
                        .frame(width: width * 0.62, height: proxy.size.height * 0.6)
                        .offset(x: width * CGFloat(octave * 7 + black.after + 1) - width * 0.31)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func key(pitch: Int, black: Bool) -> some View {
        let lit = held.contains(pitch)
        let fill = lit ? color : black ? Color.keyboardGraphite : Color.studioText.opacity(0.92)
        return RoundedRectangle(cornerRadius: Luz.Radius.key, style: .continuous)
            .fill(fill)
            .overlay { RoundedRectangle(cornerRadius: Luz.Radius.key, style: .continuous).strokeBorder(Color.outline, lineWidth: 0.5) }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !held.contains(pitch) { held.insert(pitch); play(pitch, true) } }
                .onEnded { _ in held.remove(pitch); play(pitch, false) })
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: MusicalNotation.noteName(pitch, keyRoot: 0, minor: false)))
            .accessibilityAddTraits([.isButton, .playsSound])
            .accessibilityAction {
                play(pitch, true)
                Task { @MainActor in try? await Task.sleep(for: .milliseconds(400)); play(pitch, false) }
            }
    }
}

/// Loads the unit's view controller (or learns it has none) and its preferred size.
@MainActor @Observable final class PluginViewModel {
    var controller: UIViewController?
    var noScreen = false
    var preferredSize: CGSize?

    func load(_ unit: AVAudioUnit?) {
        guard let unit, controller == nil else { return }
        unit.auAudioUnit.requestViewController { [weak self] made in
            let box = PluginControllerBox(made)
            Task { @MainActor in
                guard let self else { return }
                if let value = box.value {
                    self.controller = value
                    let size = value.preferredContentSize
                    self.preferredSize = size.width > 0 && size.height > 0 ? size : nil
                } else { self.noScreen = true }
            }
        }
    }

    /// The plug-in's preferred size fitted into `space` without stretching (the rest stays ink); all of it when the
    /// plug-in names no size.
    func fitted(in space: CGSize) -> CGSize {
        guard let preferred = preferredSize else { return space }
        let scale = min(1, min(space.width / preferred.width, space.height / preferred.height))
        return CGSize(width: preferred.width * scale, height: preferred.height * scale)
    }
}

private final class PluginControllerBox: @unchecked Sendable {
    let value: UIViewController?
    init(_ value: UIViewController?) { self.value = value }
}

struct HostedController: UIViewControllerRepresentable {
    let controller: UIViewController
    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

// MARK: Where to choose (§3.1)

/// "AUv3 plugins" in the browser's families (`.assign`; on a drum track, drum machines only).
struct PluginFamilyTile: View {
    let drums: Bool
    @State private var count = 0

    var body: some View {
        NavigationLink(value: BrowserRoute.plugins) {
            HStack(spacing: 12) {
                LuzArtTile(asset: "family-plugins", symbol: "puzzlepiece.extension", shape: RoundedRectangle(cornerRadius: 10, style: .continuous), side: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: PluginCopy.text("AUv3 plugins")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                    Text(verbatim: PluginCopy.format("%@ installed", String(count))).font(.caption).foregroundStyle(Color.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
            }
            .padding(8)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.outline, lineWidth: 0.75) }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: PluginCopy.text("AUv3 plugins") + ", " + PluginCopy.format("%@ installed", String(count))))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("sound-bank.family.plugins")
        .task { count = PluginCatalog.instruments(forDrums: drums).count }
    }
}

/// The installed instrument plug-ins, one row each; Use puts the chosen one on the track.
struct PluginFamilyPage: View {
    @Bindable var session: Session
    let trackID: UUID
    var onFinish: () -> Void = {}
    @State private var entries: [PluginCatalog.Entry] = []
    @State private var loaded = false
    @State private var selection: PluginCatalog.Entry?
    @State private var listening = PluginListen()
    @Environment(\.openURL) private var openURL

    private var track: Track? { session.project.tracks.first { candidate in candidate.id == trackID } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if loaded && entries.isEmpty { empty } else { ForEach(entries) { entry in row(entry) } }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(Color.ink)
        .navigationTitle(Text(verbatim: PluginCopy.text("AUv3 plugins")))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) { if let selection { useBar(selection) } }
        .task {
            entries = PluginCatalog.instruments(forDrums: track?.role == .drums)
            loaded = true
        }
        .onDisappear { listening.stop() }
    }

    private var empty: some View {
        LuzEmptyState(symbol: "puzzlepiece.extension", title: PluginCopy.key("No instrument plugins"),
                      detail: PluginCopy.key("Install AUv3 instruments from the App Store; they show up here."),
                      action: (PluginCopy.key("Open the App Store"), { if let url = URL(string: "https://apps.apple.com/search?term=AUv3%20instrument") { openURL(url) } }),
                      art: "empty-plugins")
            .accessibilityIdentifier("sound-bank.plugins.empty")
    }

    private func row(_ entry: PluginCatalog.Entry) -> some View {
        let chosen = selection?.id == entry.id
        return HStack(spacing: 12) {
            Button { selection = entry } label: {
                HStack(spacing: 12) {
                    LuzArtTile(asset: "family-plugins", symbol: "puzzlepiece.extension", shape: RoundedRectangle(cornerRadius: 10, style: .continuous), side: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: entry.reference.name).font(.headline).foregroundStyle(Color.studioText).lineLimit(2)
                        Text(verbatim: entry.reference.maker).font(.caption).foregroundStyle(Color.muted)
                    }
                    Spacer(minLength: 0)
                    if chosen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.mint).accessibilityHidden(true) }
                }
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(StudioQuietButtonStyle())
            .accessibilityAddTraits(chosen ? .isSelected : [])
            .accessibilityIdentifier("sound-bank.row.plugin.\(entry.reference.componentKey)")
            Button { listening.toggle(entry.reference) } label: {
                Group {
                    if listening.loading == entry.id { ProgressView() }
                    else { Image(systemName: listening.playing == entry.id ? "stop.fill" : "speaker.wave.2") }
                }
                .frame(width: 44, height: 44)
            }
            .buttonStyle(StudioQuietButtonStyle())
            .accessibilityLabel(Text(verbatim: listening.loading == entry.id ? PluginCopy.text("Loading the plugin…") : entry.reference.name))
            .accessibilityIdentifier("sound-bank.row.plugin.\(entry.reference.componentKey).listen")
        }
        .padding(.horizontal, 8)
        .background(chosen ? Color.mint.opacity(0.08) : Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
    }

    private func useBar(_ entry: PluginCatalog.Entry) -> some View {
        Button {
            listening.stop()
            if session.assignInstrumentPlugin(entry.reference, to: trackID) { onFinish() }
        } label: {
            // 63: one verb across the Sound sheet («Применить»), as on the instrument browser's bar.
            Text(verbatim: PluginCopy.format("Apply “%@”", entry.reference.name)).glassActionLabel(prominent: true)
        }
        .luzFloatingAction(prominent: true)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .accessibilityIdentifier("sound-bank.apply")
    }
}

/// Listen on a plug-in row: the first time "Loading the plugin…", then a 4-second phrase through the plug-in.
@MainActor @Observable final class PluginListen {
    var loading: String?
    var playing: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var player: AVAudioPlayerNode?

    func toggle(_ reference: PluginReference) {
        let id = "\(reference.type)-\(reference.subtype)-\(reference.manufacturer)"
        if playing == id || loading == id { stop(); return }
        stop()
        loading = id
        task = Task { @MainActor [weak self] in
            let phrase: [PluginEditing.BounceNote] = [60, 64, 67, 72, 67, 64].enumerated().map { index, pitch in
                PluginEditing.BounceNote(start: Double(index) * 0.5, end: Double(index) * 0.5 + 0.45, pitch: pitch, velocity: 96)
            }
            guard let samples = try? await PluginHost.bounce(reference, notes: phrase, seconds: 4), let self, !Task.isCancelled else {
                self?.loading = nil; return
            }
            self.loading = nil
            self.play(samples, id: id)
        }
    }

    private func play(_ samples: [Float], id: String) {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)), let channel = buffer.floatChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in channel[0].update(from: source.baseAddress!, count: samples.count) }
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        do { try engine.start() } catch { return }
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        player.play()
        self.engine = engine; self.player = player; playing = id
        task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4.2))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        task?.cancel(); task = nil
        player?.stop(); engine?.stop()
        player = nil; engine = nil; loading = nil; playing = nil
    }
}

// MARK: Mixer › master › Plugins… (PluginsView 2.0)

/// "Instruments on tracks": each plug-in track with Screen and Remove; "Put a plugin on a track…".
struct PluginTracksSection: View {
    @Bindable var session: Session
    let target: UUID?
    @State private var screen: UUID?

    var body: some View {
        let hosted = session.project.tracks.filter { track in track.instrumentPlugin != nil }
        SwiftUI.Section {
            ForEach(hosted) { track in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: track.displayName).font(.body.weight(.medium))
                        Text(verbatim: track.instrumentPlugin?.title ?? "").font(.caption).foregroundStyle(Color.muted)
                    }
                    Spacer()
                    Button { screen = track.id } label: { Text(verbatim: PluginCopy.text("Screen")).frame(minHeight: 44) }
                        .buttonStyle(.borderless).accessibilityIdentifier("plugins.track.\(track.id.uuidString).screen")
                    Button(role: .destructive) { session.removeInstrumentPlugin(track.id) } label: { Text(verbatim: PluginCopy.text("Remove")).frame(minHeight: 44) }
                        .buttonStyle(.borderless).accessibilityIdentifier("plugins.track.\(track.id.uuidString).remove")
                }
                .accessibilityElement(children: .contain)
            }
            if let target {
                NavigationLink { PluginFamilyPage(session: session, trackID: target) } label: {
                    Label { Text(verbatim: PluginCopy.text("Put a plugin on a track…")) } icon: { Image(systemName: "puzzlepiece.extension") }
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("plugins.assign")
            }
        } header: { Text(verbatim: PluginCopy.text("Instruments on tracks")) }
        .sheet(item: Binding(get: { screen.map { id in PluginScreenTarget(id: id) } }, set: { value in screen = value?.id })) { item in
            PluginScreen(session: session, trackID: item.id)
        }
    }
}

private struct PluginScreenTarget: Identifiable { let id: UUID }

// MARK: Settings (§7)

/// "Keep plugin sound in songs": new plug-in tracks freeze their sound right away (off by default).
struct PluginSettingsToggle: View {
    @AppStorage(PluginInstrumentHost.freezeByDefaultKey) private var freeze = false

    var body: some View {
        SwiftUI.Section {
            Toggle(isOn: $freeze) { Text(verbatim: PluginCopy.text("Keep plugin sound in songs")) }
                .tint(.mint).accessibilityIdentifier("settings.plugins.freeze")
        } header: { Text(verbatim: PluginCopy.text("Plugins")) } footer: {
            Text(verbatim: PluginCopy.text("Songs take more space but sound the same where the plugins aren't installed."))
        }
    }
}
