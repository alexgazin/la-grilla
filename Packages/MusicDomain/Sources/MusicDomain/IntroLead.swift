import Foundation

// MARK: - 73 · "Start with a handpan" (the musician's feedback on generated songs)
//
// "The prompt says the song starts with a handpan, but the piano plays": a song has one sound per track for the whole
// song, so an instrument the words ask for only at the start had no place: it was either dropped for the band's own
// sound or, when it took the chord track, played under the whole song. Now a request that opens with an instrument
// ("start with a handpan, then a rock band", «начни с хэндпана») gives that instrument the intro, played as an
// arpeggio over the intro's chords on a track of its own, while the other tracks rest in the intro and come in after
// it. The words are read by the app, so the intro does not depend on what Claude happens to choose.
public enum IntroLead {
    /// An instrument the request opens with.
    public struct Request: Equatable, Sendable {
        /// The catalog id.
        public var id: String
        /// The request's words (`InstrumentRequest.words`) that name it, an opener and the instrument.
        var phrase: Range<Int>
    }

    /// Words that open a request's first part (prefix match): "start with", "begins with", "intro on", «начни с», «открывает».
    static let openers = ["start", "begin", "open", "intro", "нач", "откр", "вступлен", "интро"]
    /// The openers that are nouns, so the instrument may stand before them ("handpan intro").
    static let nouns = ["intro", "вступлен", "интро"]
    /// How many words after an opener may come before the instrument ("start the song with a soft").
    static let reach = 5
    /// Words that end the phrase: the instrument after them is another part's.
    static let ends: Set<String> = ["then", "after", "later", "потом", "затем", "после", "далее"]

    /// The instrument the words open with, or nil. An instrument the words also name somewhere else is wanted for the whole
    /// song, so it is no intro (nil).
    public static func parse(_ text: String) -> Request? {
        let words = InstrumentRequest.words(text)
        let readings = InstrumentRequest.readings(words)
        for (index, word) in words.enumerated() where openers.contains(where: { word.hasPrefix($0) }) {
            // "handpan intro", «хэндпан вступление»: the instrument stands right before the noun.
            if nouns.contains(where: { word.hasPrefix($0) }),
               let before = readings.first(where: { $0.index + $0.length == index && !$0.negated && !$0.entry.isKit }),
               !readings.contains(where: { $0.entry.id == before.entry.id && $0.index != before.index }) {
                return Request(id: before.entry.id, phrase: before.index..<index)
            }
            var step = index + 1
            while step < words.count, step <= index + reach {
                let next = words[step]
                if ends.contains(next) || (InstrumentRequest.isPunctuation(next) && next != ",") { break }
                if let reading = readings.first(where: { $0.index == step && !$0.negated && !$0.entry.isKit }) {
                    let others = readings.filter { $0.entry.id == reading.entry.id && $0.index != reading.index }
                    if !others.isEmpty { return nil }
                    return Request(id: reading.entry.id, phrase: index..<(reading.index + reading.length))
                }
                step += 1
            }
        }
        return nil
    }

    /// The words with the instrument's own words taken out, so the band is read without it ("start with, then rock").
    public static func removing(_ request: Request, from text: String) -> String {
        let words = InstrumentRequest.words(text)
        let named = words.indices.filter { request.phrase.contains($0) && InstrumentRequest.readings([words[$0]]).first?.entry.id == request.id }
        return words.enumerated().filter { !named.contains($0.offset) }.map(\.element).joined(separator: " ")
    }

    /// The arpeggio the intro instrument plays over one chord, in ticks from the part's start.
    static func arpeggio(_ chord: Chord, from start: Int, to end: Int, range: ClosedRange<Int>) -> [NoteEvent] {
        let eighth = ppq / 2
        // The chord's tones from a root near the middle of the instrument, up to two octaves.
        var base = 48 + ((chord.root - 48) % 12 + 12) % 12
        while base < range.lowerBound { base += 12 }
        while base + 12 > range.upperBound, base - 12 >= range.lowerBound { base -= 12 }
        var tones = Set(chord.effectiveIntervals.map { $0 % 12 }).sorted().map { base + $0 }
        tones += tones.map { $0 + 12 }
        tones = tones.filter { range.contains($0) }.sorted()
        guard tones.count >= 3 else { return [] }
        // Up through four tones and back down: 1 2 3 4 3 2, a soft ring on each.
        let order = [0, 1, 2, 3, 2, 1].map { min($0, tones.count - 1) }
        var notes: [NoteEvent] = []
        var tick = start, position = 0
        while tick < end {
            let accent = (tick % barTicks) % (2 * ppq) == 0
            let length = max(1, min(Int(Double(eighth) * 1.8), end - tick))
            notes.append(NoteEvent(tick: tick, duration: length, pitch: tones[order[position % order.count]], velocity: accent ? 78 : 64))
            tick += eighth
            position += 1
        }
        return notes
    }

    /// Plays the intro on the requested instrument. Returns true when it did. The first part named like an intro (else the
    /// first part) is the intro; `only` limits it to the parts this backing wrote; the other tracks rest in it.
    @discardableResult
    public static func perform(_ project: inout Project, request: Request, only: Set<UUID>? = nil) -> Bool {
        guard let entry = InstrumentCatalog.entry(request.id), !entry.isKit, project.tracks.count < 8,
              let harmony = project.tracks.firstIndex(where: { $0.role == .harmony }) else { return false }
        guard let sectionIndex = project.sections.firstIndex(where: { StyleHarmony.kind(of: $0.name) == .intro })
                ?? (project.sections.isEmpty ? nil : 0) else { return false }
        let section = project.sections[sectionIndex]
        if let only, !only.contains(section.id) { return false }
        let chords = Arrangement.harmony(project, section: section).filter { $0.duration > 0 }
        guard !chords.isEmpty else { return false }
        let range = entry.comfortable ?? entry.range
        var events: [NoteEvent] = []
        for event in chords {
            events += arpeggio(event.chord, from: event.tick, to: min(section.length, event.tick + event.duration), range: range)
        }
        guard !events.isEmpty else { return false }
        // A track of its own, in the sound of the request (a copy of the chord track, as the guitar's riff is).
        var line = project.tracks[harmony]
        line.id = UUID(); line.role = .melody; line.name = trackName; line.clips = []
        line.locked = nil; line.solo = false; line.mutedPads = nil; line.studioKitOwnPads = nil; line.guideVoice = nil
        line.pluginFreeze = nil; line.instrumentPlugin = nil; line.glide = nil
        line.studioSound = entry.id; line.synth = nil
        project.tracks.append(line)
        let track = project.tracks.count - 1
        BeatMachine.place(Pattern(length: section.length, notes: events), on: track, section: section, in: &project)
        // Everything else rests in the intro: the band comes in after it.
        let resting = project.tracks.indices.filter { $0 != track && project.tracks[$0].guideVoice == nil && project.tracks[$0].id != ClickTrack.id }
            .map { project.tracks[$0].id }
        try? BackingEditor.update([section.id], in: &project) { backing in
            backing.restingTracks = (backing.restingTracks ?? []) + resting.filter { !(backing.restingTracks ?? []).contains($0) }
        }
        return true
    }

    /// The track the intro instrument plays on.
    public static let trackName = "Intro"
}
