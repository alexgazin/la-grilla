import AppIntents
import Foundation
import MusicDomain

// MARK: - 66 · K: App Shortcuts in English and Russian
//
// The guidelines report (December 2026, system surfaces): "New song", "Record an idea" and "Open a song" as App
// Shortcuts, so they run from Siri, Spotlight, the Action button and Shortcuts without setup. The phrases below are
// English; `AppShortcuts.strings` (en, ru) carries every phrase in Russian. Intents only open the app and leave a
// `LaunchRequest`; nothing musical passes through the system.

/// The four song starters for Siri and Shortcuts (`SongStarter`).
enum SongStarterOption: String, AppEnum {
    case popFour, lofi, blues12, ballad
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Song starter" }
    static var caseDisplayRepresentations: [SongStarterOption: DisplayRepresentation] {
        [.popFour: "Pop in four chords", .lofi: "Lo-fi", .blues12: "12-bar blues", .ballad: "Ballad"]
    }
}

struct NewSongIntent: AppIntent {
    static var title: LocalizedStringResource { "Start a new song" }
    static var description: IntentDescription { IntentDescription("Opens La Grilla on a new song from a starter: chords, a beat and bass, already playing.") }
    static var openAppWhenRun: Bool { true }
    @Parameter(title: "Song starter") var starter: SongStarterOption?
    static var parameterSummary: some ParameterSummary { Summary("New song from \(\.$starter)") }
    @MainActor func perform() async throws -> some IntentResult {
        LaunchRequest.post(LaunchRequest(kind: .newSong, starter: starter?.rawValue))
        return .result()
    }
}

struct PlaySongIntent: AppIntent {
    static var title: LocalizedStringResource { "Play my song" }
    static var description: IntentDescription { IntentDescription("Opens La Grilla and plays the song you worked on last.") }
    static var openAppWhenRun: Bool { true }
    @MainActor func perform() async throws -> some IntentResult {
        LaunchRequest.post(LaunchRequest(kind: .playSong))
        return .result()
    }
}

struct LaGrillaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NewSongIntent(), phrases: ["Start a new song in \(.applicationName)", "New song in \(.applicationName)",
                                                       "Start a \(\.$starter) song in \(.applicationName)"],
                    shortTitle: "New song", systemImageName: "music.note")
        AppShortcut(intent: RecordIdeaIntent(), phrases: ["Record an idea in \(.applicationName)", "Hum an idea in \(.applicationName)"],
                    shortTitle: "Record idea", systemImageName: "mic")
        AppShortcut(intent: OpenProjectIntent(), phrases: ["Open \(\.$target) in \(.applicationName)"],
                    shortTitle: "Open project", systemImageName: "music.note.list")
        AppShortcut(intent: PlaySongIntent(), phrases: ["Play my song in \(.applicationName)", "Play my song with \(.applicationName)"],
                    shortTitle: "Play song", systemImageName: "play.fill")
        AppShortcut(intent: NewBeatIntent(), phrases: ["Start a new beat in \(.applicationName)", "New beat in \(.applicationName)"],
                    shortTitle: "New beat", systemImageName: "square.grid.3x3")
        AppShortcut(intent: OpenStudioIntent(), phrases: ["Open \(.applicationName)", "Continue in \(.applicationName)"],
                    shortTitle: "Open last project", systemImageName: "music.note.list")
        AppShortcut(intent: ExportProjectIntent(), phrases: ["Export my song from \(.applicationName)"],
                    shortTitle: "Export song", systemImageName: "square.and.arrow.up")
    }
}
