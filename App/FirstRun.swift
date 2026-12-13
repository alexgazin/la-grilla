import AVFAudio
import MusicDomain
import SwiftUI

// MARK: - 66 · K: the first run, song starters, section skipping and the play shortcut

/// The first run (`FirstRunPolicy`): the card above the grid while the songs it opened are on screen.
@MainActor @Observable final class FirstRun {
    static let shared = FirstRun()
    private(set) var active = false
    /// The songs the first run opened (the first starter and any starter picked from the card).
    private(set) var songs: Set<UUID> = []
    /// Another app's audio was playing when La Grilla launched: the first run never cuts into it.
    @ObservationIgnored private(set) var otherAudioAtLaunch = false

    private init() {}

    /// From `LaGrillaApp.init`, before the studio configures the audio session.
    func noteLaunch() { otherAudioAtLaunch = AVAudioSession.sharedInstance().isOtherAudioPlaying }
    func begin() { active = true }
    func adopt(_ id: UUID) { if active { songs.insert(id) } }
    func finish() { active = false; songs = [] }
    /// The card shows over one of the first run's songs.
    func shows(_ project: Project) -> Bool { active && songs.contains(project.id) }
}

extension Session {
    /// 66 · A song starter as a new song, with "Sound for new songs" as `create` applies it, opened on Grid and
    /// playing. Each starter is local, editable music (`SongStarters`).
    @discardableResult func openStarter(_ starter: SongStarter, play: Bool = true) async -> Bool {
        do {
            var song = try SongStarters.make(starter, name: OnboardingCopy.text(starter.title))
            var defaults = SoundDefaults.load()
            if !Build59Launch.current.genreInstruments { defaults.instruments = false }
            defaults.apply(to: &song, genre: nil)
            if Build60Launch.current.playersOnNewSongs { SessionPlayers.turnOn(in: &song) }
            guard await saveNewProject(song) else { return false }
        } catch { message = error.localizedDescription; return false }
        FirstRun.shared.adopt(project.id)
        sheet = nil
        tab = 0
        if play, !audio.playing { togglePlay() }
        return true
    }

    /// 66 · The first run: "Pop in four chords" (I–V–vi–IV in C) as the first song, already playing unless another
    /// app's audio or VoiceOver is on (the card offers Play then). If the starter cannot be saved, the song made at
    /// bootstrap plays instead.
    func beginFirstRun(autoplay: Bool) async {
        FirstRun.shared.begin()
        if await openStarter(.popFour, play: autoplay) { return }
        FirstRun.shared.adopt(project.id)
        if autoplay, !audio.playing { togglePlay() }
    }

    /// 66 · Next / previous section from the lock screen, Control Center and headphones (`SectionNavigation`).
    /// Perform queues the part (as a tap on it does); otherwise the part is selected and playback jumps to it.
    func skipSection(_ step: Int) {
        guard !recording, !armed else { return }
        let sections = displayProject.sections
        let tick = performance.contextActive ? section.start : Int(audio.tick)
        guard let index = SectionNavigation.target(from: tick, step: step, sections: sections) else { return }
        let target = sections[index]
        select(target)
        if !performance.contextActive, audio.playing { audio.seek(target.start) }
    }

    /// 66 · "Play my song" (App Shortcut): the song on screen from the start of its part.
    func playFromShortcut() {
        sheet = nil
        tab = 0
        if !audio.playing { togglePlay() }
    }
}
