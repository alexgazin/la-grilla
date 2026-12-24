import Foundation

/// 84 · What the composer opens with over a song: what stays because it is the musician's, and what the app may write anew because it was its
/// own. The musician sees every choice and may change it.
public struct ComposerStart: Equatable, Sendable {
    public var form: BackingBrief.Form
    public var keepsKey: Bool
    public var keepsTempo: Bool
    /// The parts whose chords stay.
    public var lockedSections: Set<UUID>

    /// Every part, every chord, the key and the tempo stay.
    public static func keepingAll(_ project: Project) -> ComposerStart {
        ComposerStart(lockedSections: BackingBrief.lockingWrittenChords(project))
    }

    public init(form: BackingBrief.Form = .keep, keepsKey: Bool = true, keepsTempo: Bool = true, lockedSections: Set<UUID> = []) {
        self.form = form; self.keepsKey = keepsKey; self.keepsTempo = keepsTempo; self.lockedSections = lockedSections
    }

    /// `words`: the request the composer opens with (from the Assistant or a new song); empty when it is opened from Tools.
    public init(over project: Project, words: String = "") {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        self = Self.keepingAll(project)
        if AppMusic.hasOwn(project) {
            // Music goes under their melody, words or recording. A style asked for may bring its tempo, except under a recording.
            keepsTempo = words.isEmpty || !(project.audioTracks ?? []).isEmpty
            return
        }
        // An empty form laid out by hand is filled as it is; the key and the tempo of a new project are nobody's.
        if words.isEmpty, AppMusic.isLaidOut(project) {
            keepsKey = !AppMusic.choseKey(project) || BackingBrief.staysInKey(project, form: .keep, lockedSections: [])
            keepsTempo = !AppMusic.choseTempo(project)
            return
        }
        // From Tools, over chords or drums the app did not write (or an arrangement moved by hand), a backing goes under what is there.
        let empty = !AppMusic.holdsMusic(project)
        guard !words.isEmpty || AppMusic.wroteWhole(project) || !(AppMusic.hasChords(project) || AppMusic.hasOwnDrums(project)) else { return }
        // Everything there is the app's, or the words ask for another song.
        self = ComposerStart(form: .free, keepsKey: false, keepsTempo: false, lockedSections: [])
        let named = AppMusic.Choices.named(in: words)
        // Picked for the song: in the new-song sheet for the first one; for the next one it counts until words describe another song.
        if let known = project.appMusic, empty || words.isEmpty, !known.isEmpty {
            keepsKey = !AppMusic.choseKey(project) && !named.contains(.key)
            keepsTempo = !AppMusic.choseTempo(project) && !named.contains(.tempo)
        }
        // What is locked plays on at its tempo, unless the words name another.
        if !HeldTracks(project).isEmpty, !named.contains(.tempo) { keepsTempo = true }
        if BackingBrief.staysInKey(project, form: .free, lockedSections: [], words: words) { keepsKey = true }
    }

    /// The choices when the musician picks another form: a song that is kept or added to keeps its chords, its key and its tempo, as one of
    /// their own does. Back to the form the composer opened with, back to what it opened with.
    public func choosing(_ next: BackingBrief.Form, over project: Project, opening: ComposerStart) -> ComposerStart {
        guard next != form else { return self }
        if next == opening.form { return opening }
        var result = next == .free ? self : Self.keepingAll(project)
        result.form = next
        return result
    }

    /// The request with these choices.
    public func brief(style: String = "", mood: String = "", variation: Int = 0) -> BackingBrief {
        var brief = BackingBrief(style: style, mood: mood, form: form, lockedSections: lockedSections, variation: variation)
        brief.keepsKey = keepsKey; brief.keepsTempo = keepsTempo
        return brief
    }
}

public extension BackingBrief {
    /// True where the key cannot change whatever is asked for: the song is tuned to a scale (the musician's handpan), parts are added to it, or
    /// something that plays pitches stays in it. A scale that belongs to no instrument gives way to another key that `words` name, and to chords
    /// they write out that it does not hold.
    static func staysInKey(_ project: Project, form: Form, lockedSections: Set<UUID>, words: String = "") -> Bool {
        if form == .append { return true }
        if let scale = project.scale, scale.layout != nil || scale.kind == "custom" || !leavesScale(project, words: words) { return true }
        let held = HeldTracks(project)
        if form == .free { return held.pitched }
        return held.pitched || !lockedSections.isDisjoint(with: lockingWrittenChords(project)) || !(project.audioTracks ?? []).isEmpty
            || project.tracks.contains { $0.role == .melody && !AppMusic.notes(of: $0, in: project).isEmpty }
    }

    private static func leavesScale(_ project: Project, words: String) -> Bool {
        SongFormBrief.spelledKey(words).map { $0 != (project.keyRoot, project.minor) } ?? false || WrittenChords.lines(words, root: project.keyRoot, minor: project.minor).contains { line in
            line.minor == nil && line.steps.contains { ScaleChords.nearest($0.chord, in: project) != $0.chord }
        }
    }

    /// True when a locked track holds music: it plays on in the next song, which keeps the parts it lies on.
    static func holdsLockedMusic(_ project: Project) -> Bool { !HeldTracks(project).isEmpty }

    /// The brief as the song allows it. "Add parts after mine" changed the key and the tempo of the parts that were there, and a song tuned to a
    /// handpan was moved off it.
    internal func fitting(_ project: Project) -> BackingBrief {
        var brief = self
        if form == .append { brief.keepsTempo = true }
        if Self.staysInKey(project, form: form, lockedSections: lockedSections, words: style + " " + mood) { brief.keepsKey = true }
        return brief
    }

    /// The song without its scale, where it moves to a key the words name.
    internal func tuned(_ project: Project) -> Project {
        guard !keepsKey, project.scale != nil else { return project }
        var song = project
        song.scale = nil
        return song
    }

    /// The plan of a composer that takes the key and the tempo together, where only one of them may be the musician's: the other is chosen as
    /// for a new song, then the song is written in both.
    internal func planned(over project: Project, by write: (BackingBrief, Project) -> BackingPlan) -> BackingPlan {
        let brief = fitting(project), project = brief.tuned(project)
        guard brief.keepsKey != brief.keepsTempo, project.scale == nil else { return write(brief, project) }
        var open = brief, closed = brief, song = project
        open.keepKeyAndTempo = false; closed.keepKeyAndTempo = true
        let free = write(open, project)
        if brief.keepsKey { song.bpm = Double(free.tempo) }
        else if let root = ClaudeBacking.roots.firstIndex(of: free.key.root) { song.keyRoot = root; song.minor = free.key.mode == "minor" }
        return write(closed, song)
    }

    /// A key or a tempo the words name although the song keeps its own, for the notes under the answer.
    internal func unmet(_ words: String, in project: Project) -> [String] {
        guard project.appMusic != nil || AppMusic.holdsMusic(project) else { return [] }
        var notes: [String] = []
        if keepsKey, let key = SongFormBrief.spelledKey(words), key != (project.keyRoot, project.minor) {
            notes.append(String(format: NSLocalizedString("The song stays in %@.", comment: "AI repair"), project.keyName))
        }
        if keepsTempo, let tempo = MusicStyleProfile.spelledTempo(words), tempo != Int(project.bpm.rounded()) {
            notes.append(String(format: NSLocalizedString("The song stays at %d BPM.", comment: "AI repair"), Int(project.bpm.rounded())))
        }
        return notes
    }
}

extension AppMusic.Choices {
    /// What the app was free to choose for a request over `last`.
    static func free(_ brief: BackingBrief, over last: Project) -> AppMusic.Choices {
        var result: AppMusic.Choices = []
        if !brief.keepsKey { result.insert(.key) }
        if !brief.keepsTempo { result.insert(.tempo) }
        guard brief.form == .free else { return result }
        result.insert(.ghosts)   // 85
        let held = HeldTracks(last)
        if !held.pitched { result.insert(.chords) }
        // The parts stay under a locked track, and stay whose they were.
        if held.isEmpty || AppMusic.choseForm(last) { result.insert(.form) }
        return result
    }

    /// Whether the words of a request name a key, a tempo.
    static func named(in words: String) -> AppMusic.Choices {
        var result: AppMusic.Choices = []
        if SongFormBrief.spelledKey(words) != nil { result.insert(.key) }
        if DrumTouchWords(words).ghosts != nil { result.insert(.ghosts) }   // 85
        if MusicStyleProfile.spelledTempo(words) != nil { result.insert(.tempo) }
        return result
    }

    /// What of `song` stands in the words it was asked for with: its key, its tempo, its chords.
    static func given(by words: String, in song: Project) -> AppMusic.Choices {
        var result: AppMusic.Choices = []
        if let key = SongFormBrief.spelledKey(words), key == (song.keyRoot, song.minor) { result.insert(.key) }
        if let tempo = MusicStyleProfile.spelledTempo(words), tempo == Int(song.bpm.rounded()) { result.insert(.tempo) }
        if DrumTouchWords(words).ghosts != nil { result.insert(.ghosts) }   // 85
        let named = Set(WrittenChords.lines(words, root: song.keyRoot, minor: song.minor).flatMap { $0.steps.map(\.chord.root) })
        if !named.isEmpty, named.isSubset(of: Set(song.patterns.flatMap(\.chords).map(\.chord.root))) { result.insert(.chords) }
        return result
    }
}

extension AppMusic {
    static func hasChords(_ project: Project) -> Bool { !chords(project).isEmpty }

    /// Drums that play and that the app did not write; a song from before it remembered anything cannot tell.
    static func hasOwnDrums(_ project: Project) -> Bool { project.appMusic.map { !beats(project).isSubset(of: $0) } ?? false }
}
