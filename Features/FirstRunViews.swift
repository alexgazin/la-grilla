import MusicDomain
import SwiftUI

// MARK: - 66 · K: the first run on a playing loop, song starters and starter progressions
//
// The guidelines report (December 2026, «Онбординг и пустые состояния»): the first launch opens on a loop that
// already plays, not on a form; four starters are one tap away; an empty part offers progressions to hear.
// The welcome sheet of 60 (GettingStartedView) stays as "More ways to start" and in Settings, unchanged.

/// `Onboarding.strings` (group K, build 66).
enum OnboardingCopy {
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Onboarding", comment: "") }
    static func format(_ key: String, _ arguments: CVarArg...) -> String { String(format: text(key), locale: Locale.current, arguments: arguments) }
    static func key(_ key: String) -> LocalizedStringKey { LocalizedStringKey(text(key)) }
}

/// The first run's card above the grid while the starter loop plays: what to touch first, the four starters,
/// Play/Stop and the welcome paths of 60. Closing it ends the first run for good.
struct FirstRunCard: View {
    @Bindable var session: Session
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let playing = session.audio.playing
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: playing ? "speaker.wave.2.fill" : "music.note")
                    .font(.headline).foregroundStyle(Color.mint).frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                Text(verbatim: OnboardingCopy.text(playing ? "Your first loop is playing" : "Your first loop is ready"))
                    .font(.headline).foregroundStyle(Color.studioText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("firstrun.title")
                Spacer(minLength: 4)
                Button { FirstRun.shared.finish() } label: {
                    Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Color.muted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, -10).padding(.trailing, -8)
                .accessibilityLabel(Text(verbatim: OnboardingCopy.text("Close")))
                .accessibilityIdentifier("firstrun.close")
            }
            Text(verbatim: OnboardingCopy.text("Tap any chord in the grid to change it: you hear it on the next pass. Or start from a song starter:"))
                .font(.subheadline).foregroundStyle(Color.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("firstrun.hint")
            starters
            actions
        }
        .padding(12)
        .modifier(StudioSurface())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("firstrun.card")
    }

    private var starters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SongStarter.allCases) { starter in
                    Button { Task { await session.openStarter(starter) } } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label { Text(verbatim: OnboardingCopy.text(starter.title)) } icon: { Image(systemName: starter.symbol) }
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText).lineLimit(1)
                            Text(verbatim: starter.numerals).font(.caption).foregroundStyle(Color.muted).lineLimit(1)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .frame(minHeight: 52, alignment: .leading)
                    }
                    .buttonStyle(StudioQuietButtonStyle(radius: StudioMetrics.controlRadius))
                    .background(Color.raised, in: RoundedRectangle(cornerRadius: StudioMetrics.controlRadius, style: .continuous))
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text(verbatim: OnboardingCopy.text(starter.title) + ", " + starter.numerals))
                    .accessibilityHint(Text(verbatim: OnboardingCopy.text("Makes a new song and plays it")))
                    .accessibilityIdentifier("firstrun.starter.\(starter.rawValue)")
                }
            }
        }
        .scrollClipDisabled()
    }

    @ViewBuilder private var actions: some View {
        let playing = session.audio.playing
        let play = Button { session.togglePlay() } label: {
            Label { Text(verbatim: OnboardingCopy.text(playing ? "Stop" : "Play")) } icon: { Image(systemName: playing ? "stop.fill" : "play.fill") }
        }
        .buttonStyle(StudioActionStyle(prominent: !playing))
        .accessibilityIdentifier("firstrun.play")
        let more = Button { session.presentEditor(.gettingStarted) } label: {
            Label { Text(verbatim: OnboardingCopy.text("More ways to start")) } icon: { Image(systemName: "square.grid.2x2") }
        }
        .buttonStyle(StudioActionStyle(prominent: false))
        .accessibilityIdentifier("firstrun.more")
        if typeSize.isAccessibilitySize {
            VStack(spacing: 8) { play; more }
        } else {
            HStack(spacing: 10) { play; more }
        }
    }
}

/// An empty part teaches by doing: three progressions in the song's key, written through the part with one tap
/// (one Undo) and heard at once. Off under UI tests unless `--first-run` or `--starter-progressions`.
struct StarterProgressionRow: View {
    @Bindable var session: Session

    static var enabled: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return !arguments.contains("--uitesting") || arguments.contains("--first-run") || arguments.contains("--starter-progressions")
    }

    var body: some View {
        let project = session.project
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: OnboardingCopy.text("Or hear a progression in this key:"))
                .font(.caption).foregroundStyle(Color.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(StarterProgression.offered(minor: project.minor)) { progression in
                        let chords = progression.label(keyRoot: project.keyRoot, minor: project.minor)
                        Button { apply(progression) } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: chords).font(.subheadline.weight(.semibold)).foregroundStyle(Color.mint).lineLimit(1)
                                Text(verbatim: progression.numerals).font(.caption).foregroundStyle(Color.muted).lineLimit(1)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 4)
                            .frame(minHeight: 48, alignment: .leading)
                        }
                        .buttonStyle(StudioQuietButtonStyle(radius: StudioMetrics.controlRadius))
                        .background(Color.raised, in: RoundedRectangle(cornerRadius: StudioMetrics.controlRadius, style: .continuous))
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(Text(verbatim: chords + ", " + progression.numerals))
                        .accessibilityHint(Text(verbatim: OnboardingCopy.text("Writes these chords through the part and plays them")))
                        .accessibilityIdentifier("grid.progression.\(progression.id)")
                    }
                }
            }
            .scrollClipDisabled()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("grid.progressions")
    }

    private func apply(_ progression: StarterProgression) {
        let sectionID = session.section.id
        let before = session.project.revision
        session.edit { try progression.apply(to: &$0, sectionID: sectionID) }
        guard session.project.revision != before else { return }
        Luz.Haptics.selection()
        if !session.audio.playing { session.togglePlay() }
        session.showToast(OnboardingCopy.text("Chords written. Tap any of them to change it."))
    }
}
