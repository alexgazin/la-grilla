import MusicDomain
import SwiftUI

/// 60 · Where the first session starts (design §9): three paths that play without a key or the
/// network, and "Whole song" with Claude.
enum WelcomePath: String, CaseIterable, Sendable {
    case compose, beat, sing, wholeSong
}

/// I87 · 60: the first screen asks "Where shall we start?" with three equal paths (Compose, Beat,
/// Sing) and a quiet "Whole song with Claude" card; the five intro pages of 57 move to "What La
/// Grilla can do". The old identifiers stay (`welcome.title` text, `welcome.skip` in the toolbar,
/// `welcome.tour` and `welcome.start` buttons, `welcome.level.*`, `welcome.pages`). The cards are
/// content, so they stay matte: Liquid Glass belongs to floating chrome only. No lime button: the
/// three paths are equal. It can always be opened from Settings.
struct GettingStartedView: View {
    let close: () -> Void
    /// U11 · Opens the demo song with the five-step tour.
    var tour: (() -> Void)? = nil
    /// 60 · Starts a path (the presenter closes this sheet first).
    var start: ((WelcomePath) -> Void)? = nil
    /// U60 · Simple or full studio, chosen on the first launch (Settings can change it).
    @AppStorage(InterfacePreferences.featureLevelKey) private var featureLevel = FeatureLevel.full.rawValue
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    paths
                    wholeSongCard
                    links
                    levelChoice
                    emptySong
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
            }
            .background {
                // Luz: the still projects backdrop (artwork, not drawn in code) behind the intro.
                ZStack {
                    Color.ink
                    if !reduceTransparency { LuzBackdrop() }
                }.ignoresSafeArea().accessibilityHidden(true)
            }
            .navigationTitle("Getting started")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Skip", action: close).accessibilityIdentifier("welcome.skip") } }
        }.tint(.mint)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image("BrandMark").resizable().scaledToFit().frame(width: 48, height: 48).accessibilityHidden(true)
            Text("Your idea. Your groove. Your track.").font(StudioTypography.display).tracking(-0.8)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("welcome.title")
            Text(WholeSongStrings.t("Where shall we start?")).font(.title3).foregroundStyle(Color.studioText)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcome.question")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var paths: some View {
        VStack(spacing: 12) {
            WelcomePathTile(art: "onboard-compose", symbol: "square.grid.3x3", title: WholeSongStrings.t("Compose"),
                            line: WholeSongStrings.t("Chords, melody and form on the grid"), note: nil) { start?(.compose) }
                .accessibilityIdentifier("welcome.path.compose")
            WelcomePathTile(art: "onboard-beat", symbol: "square.grid.2x2.fill", title: WholeSongStrings.t("Beat"),
                            line: WholeSongStrings.t("Pads and ready beats by genre"), note: nil) { start?(.beat) }
                .accessibilityIdentifier("welcome.path.beat")
            WelcomePathTile(art: "onboard-sing", symbol: "mic", title: WholeSongStrings.t("Sing"),
                            line: WholeSongStrings.t("Hum a melody or record your voice over a beat"),
                            note: WholeSongStrings.t("I'll ask for the microphone once")) { start?(.sing) }
                .accessibilityIdentifier("welcome.path.sing")
        }
    }

    private var wholeSongCard: some View {
        let offline = Build60Launch.current.offline
        return Button { start?(.wholeSong) } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.title3.weight(.semibold)).foregroundStyle(Color.mint)
                    .frame(width: 44, height: 44).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(WholeSongStrings.t("Whole song with Claude")).font(.headline).foregroundStyle(Color.studioText)
                    Text(offline ? WholeSongStrings.t("Offline: I'll build it on this iPhone without lyrics") : WholeSongStrings.t("Describe it in words · needs Claude and the internet"))
                        .font(.footnote).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").foregroundStyle(Color.muted).accessibilityHidden(true)
            }
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioQuietButtonStyle())
        .modifier(StudioSurface())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("welcome.whole-song")
    }

    private var links: some View {
        VStack(alignment: .leading, spacing: 0) { tourLink; moreLink }
    }

    @ViewBuilder private var tourLink: some View {
        if let tour {
            Button(action: tour) { Label("Show me how it all works", systemImage: "hand.point.up.left").frame(minHeight: 44) }
                .font(.subheadline.weight(.semibold)).accessibilityIdentifier("welcome.tour")
        }
    }

    private var moreLink: some View {
        NavigationLink { WelcomeMoreView() } label: {
            Text(WholeSongStrings.t("What La Grilla can do ›")).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
        }
        .accessibilityIdentifier("welcome.more")
    }

    private var emptySong: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: close) { Text(WholeSongStrings.t("Start with an empty song")) }
                .buttonStyle(StudioActionStyle(prominent: false)).accessibilityIdentifier("welcome.start")
            // 61 · M: permissions only when needed (design §6.2–§6.3): nothing is asked at launch or here.
            Text(verbatim: MasterCopy.text("Songs save on this iPhone. Microphone, local network and notifications only when you need them, always with an explanation."))
                .font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("welcome.permissions")
            Text("Find this guide again in Settings → Getting started.").font(.caption).foregroundStyle(Color.muted)
        }
    }
}

extension GettingStartedView {
    /// U60 · "Simple" hides the advanced panels until "Show more"; "Full" shows everything.
    var levelChoice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("How much to show?").font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                ForEach(FeatureLevel.allCases, id: \.self) { level in
                    let chosen = featureLevel == level.rawValue
                    Button { featureLevel = level.rawValue; Luz.Haptics.selection() } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(LocalizedStringKey(level.title), systemImage: chosen ? "checkmark.circle.fill" : "circle").font(.subheadline.weight(.semibold))
                            Text(LocalizedStringKey(level.detail)).font(.caption2).foregroundStyle(Color.muted).lineLimit(3).multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading).padding(10)
                        .background(Color.panel.opacity(0.85), in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(chosen ? Color.mint : Color.outline.opacity(0.6), lineWidth: chosen ? 1.5 : 0.75) }
                    }
                    .buttonStyle(StudioQuietButtonStyle())
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .accessibilityIdentifier("welcome.level.\(level.rawValue)")
                }
            }
        }
    }
}

/// 60 · One path of the first screen: its picture (OpenArt, `onboard-*`), name, what it does and
/// "plays in 30 s". At large type sizes the picture sits above the text.
private struct WelcomePathTile: View {
    let art: String
    let symbol: String
    let title: String
    let line: String
    let note: String?
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 10) { picture; words }
                } else {
                    HStack(alignment: .center, spacing: 12) { picture; words; Spacer(minLength: 0) }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioQuietButtonStyle())
        .modifier(StudioSurface())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: [title, line, WholeSongStrings.t("Plays in 30 seconds")].joined(separator: ". ")))
    }

    private var picture: some View {
        LuzArtTile(asset: art, symbol: symbol, shape: RoundedRectangle(cornerRadius: 14, style: .continuous), side: 80)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(Color.studioText)
            Text(line).font(.callout).foregroundStyle(Color.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if let note { Text(note).font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("welcome.mic-note") }
            CapsuleLabel(text: playsSoon)
        }
        .multilineTextAlignment(.leading)
    }

    /// "plays in 30 s" (already in the app's language; CapsuleLabel looks it up again and keeps it).
    private var playsSoon: String { WholeSongStrings.t("plays in %@", WholeSongStrings.t("30 s")) }
}

/// 60 · "What La Grilla can do": the five intro pages of 57 (pushed from the first screen).
private struct WelcomeMoreView: View {
    @State private var page = 0

    private struct Page: Identifiable {
        let id: Int
        let symbol: String
        let title: LocalizedStringKey
        let detail: LocalizedStringKey
        let color: Color
    }
    private let pages: [Page] = [
        Page(id: 1, symbol: "square.grid.3x3", title: "Shape it in Grid", detail: "Choose chords and sections. Move clips to build your song.", color: .harmony),
        Page(id: 2, symbol: "square.grid.2x2.fill", title: "Play it in Jam", detail: "Tap the pads, record a loop, then add a melody while the groove keeps going.", color: .drums),
        Page(id: 3, symbol: "text.bubble", title: "Change it in your words", detail: "Tell the Assistant “remove the kick in the first two bars”. Hear before and after, then apply with one Undo.", color: .mint),
        Page(id: 4, symbol: "paintpalette", title: "Try a palette", detail: "Boom bap, West Coast or atmospheric chillhop on your own part, at matched loudness.", color: .bass),
        Page(id: 5, symbol: "square.and.arrow.up", title: "Take it further", detail: "Find your balance in Mixer, then export MIDI, WAV, stems or AAC to your DAW.", color: .harmony),
    ]

    var body: some View {
        VStack(spacing: 18) {
            Text("A little studio, ready when inspiration arrives.").font(.body).foregroundStyle(Color.muted)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24)
            TabView(selection: $page) {
                ForEach(Array(pages.enumerated()), id: \.element.id) { index, item in
                    IntroCard(symbol: item.symbol, title: item.title, detail: item.detail, color: item.color, active: page == index)
                        .padding(.horizontal, 24).tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .frame(minHeight: 260)
            .accessibilityIdentifier("welcome.pages")
            Spacer(minLength: 0)
        }
        .padding(.top, 12)
        .background { Color.ink.ignoresSafeArea().accessibilityHidden(true) }
        .navigationTitle(Text(WholeSongStrings.t("What La Grilla can do")))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct IntroCard: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let color: Color
    var active = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: symbol).font(.system(.largeTitle, weight: .medium)).foregroundStyle(color).accessibilityHidden(true)
                // Luz: the symbol greets each page as it becomes current.
                .symbolEffect(.bounce.up, options: .nonRepeating, value: active)
            Text(title).font(.title3.weight(.semibold))
            Text(detail).font(.callout).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: 220, alignment: .topLeading)
        // Luz: content stays matte; glass is reserved for chrome.
        .modifier(StudioSurface())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 60 · The paths

extension Session {
    /// 60 · A first-screen path, once the welcome sheet has closed: each plays without a key or the
    /// network (design §9). Compose: "Starter groove" and Backing on its Chords page. Beat: a new
    /// song in Jam with the Beat machine on its genres. Sing: "Starter groove" and the vocal studio
    /// with a "Voice" track (the microphone is asked only on Record, manager D9). Whole song: its sheet.
    func startWelcomePath(_ path: WelcomePath) {
        Task { @MainActor in
            // The welcome sheet finishes closing before the next one opens.
            try? await Task.sleep(for: .milliseconds(650))
            switch path {
            case .compose:
                guard await create(name: NSLocalizedString("Starter groove", comment: "Template name"), bpm: 92, root: 9, minor: true, bars: 4, template: .starter) else { return }
                openBacking(page: .chords)
            case .beat:
                guard await create(name: "", bpm: 90, root: 9, minor: true, bars: 8, template: .empty) else { return }
                tab = 1
                presentEditor(.beatMachine)
            case .sing:
                guard await create(name: NSLocalizedString("Starter groove", comment: "Template name"), bpm: 92, root: 9, minor: true, bars: 4, template: .starter) else { return }
                if !(project.audioTracks ?? []).contains(where: { $0.kind == .vocal }) { edit { try WholeSongRules.addVoiceTrack(to: &$0) } }
                openVocalStudio(arm: true)
            case .wholeSong:
                openWholeSong()
            }
        }
    }
}
