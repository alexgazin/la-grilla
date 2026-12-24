import Foundation

/// 84 · What the musician typed or picked in the track builder, and what it proposed.
///
/// A song made in the builder counted as the app's from the first bar to the last, so the next one asked for from Tools threw away the chords
/// that were typed there, the key and the tempo that were picked.
public extension TrackBrief {
    /// Notes that the musician chose this by hand; `false`: they took the builder's proposal.
    mutating func mark(_ choice: AppMusic.Choices, typed on: Bool = true) {
        var marks = typed ?? []
        if on { marks.insert(choice) } else { marks.remove(choice) }
        typed = marks.isEmpty ? nil : marks
    }

    /// This brief in the place of `last` (a preset, a suggestion, Claude's answer): what came through as it was typed stays the musician's.
    func following(_ last: TrackBrief) -> TrackBrief {
        var marks = last.typed ?? []
        if (root, minor) != (last.root, last.minor) { marks.remove(.key) }
        if tempo != last.tempo { marks.remove(.tempo) }
        if chordText != last.chordText { marks.remove(.chords) }
        var next = self
        marks.formUnion(typed ?? [])
        next.typed = marks.isEmpty ? nil : marks
        return next
    }

    /// The same settings, whoever chose them: a preset picked by hand is still that preset.
    func matches(_ other: TrackBrief) -> Bool {
        var one = self, two = other
        one.typed = nil; two.typed = nil
        return one == two
    }

    /// What of the finished draft is the musician's: what they typed or picked, what their description names, the parts they laid out.
    internal func given(in song: Project, prompt: String) -> AppMusic.Choices {
        var result = typed ?? []
        if let form = songForm {
            result.remove(.chords)
            if form.parts.contains(where: { !$0.chordText.isEmpty && $0.proposedChords != true }) { result.insert(.chords) }
            if !form.isLaidOut(like: .starter(keyRoot: root, minor: minor)) { result.insert(.form) }
        }
        return result.union(.given(by: prompt, in: song))
    }
}

private extension SongFormBrief {
    /// The same parts in the same order, whatever chords stand in them: those that were proposed in the last key stay when another is picked.
    func isLaidOut(like other: SongFormBrief) -> Bool {
        func bare(_ form: SongFormBrief) -> SongFormBrief {
            var form = form
            for index in form.parts.indices { form.parts[index].chordText = ""; form.parts[index].proposedChords = nil }
            return form
        }
        return bare(self) == bare(other)
    }
}

public extension AppMusic.Choices {
    /// What was picked in the new-song sheet: everything that is not what the sheet opens with (120 BPM, C major). `bpm` nil: the tempo comes
    /// with the beat or the genre.
    static func picked(bpm: Double?, root: Int, minor: Bool) -> AppMusic.Choices {
        var result: AppMusic.Choices = []
        if root != 0 || minor { result.insert(.key) }
        if let bpm, bpm != 120 { result.insert(.tempo) }
        return result
    }
}

public extension AppMusic {
    /// What the musician picked for a song that is written already ("a track in a minute" in the key of the new-song sheet) is theirs.
    static func giveBack(_ choices: Choices, in project: inout Project) {
        guard var known = project.appMusic.map(Set.init) else { return }
        if choices.contains(.key) { known.remove(key(project)) }
        if choices.contains(.tempo) { known.remove(tempo(project)) }
        if choices.contains(.chords) { known.subtract(chords(project)) }
        if choices.contains(.form) { known.remove(arrangement(project)) }
        project.appMusic = known.sorted()
    }
}
