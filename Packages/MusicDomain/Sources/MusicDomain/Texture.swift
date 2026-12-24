import Foundation

// MARK: - 65 · Texture: the body, space and fullness of a generated song (engineer R)
//
// Andrey on build 64: "the track feels boring and toy-like", the sounds "lack volume (объём) and a
// denser, beautiful fill", the keys are "only distantly like keys". What the generators wrote before
// this (read in build 65's code, measured offline in `Build65TextureTests`):
// - every track at the centre: no generator panned anything except the track builder's two echoes;
// - one classic room for every style (`MasterFX.space` nil) at the genre room's sends by role (and
//   without the studio, as on the demo song, no send at all: the mix rendered exactly mono);
// - chords as close triads inside one octave (voice leading only under a feel, between E3 and G5);
// - no sustained bed under the parts, nothing doubled in a chorus;
// - no crescendo into a chorus: only the plan's calm/normal/dense velocity steps;
// - a brass lead as one line, a cello as short separate notes.
//
// `TextureSpec` says how a style fills the room and the stereo field; `Texture.apply` writes it into
// the song as ordinary data the musician can change afterwards: the pan of each part, the studio
// room and its space, each part's voicing (`SectionBacking.voicing`), a quiet bed track, chorus
// octaves, horn-section voices, bowed legato, a fill and crash into each chorus and velocity arcs.
// Levels stay engineer B's: an added bed takes its `.layer` level from `AudibleArrangement.levels`.
// Under UI tests nothing changes unless `--sound-defaults=59` (`Texture.enabled`, as `StyleBand`).

/// How a generated song fills the room and the stereo field. A plain value with defaults: the
/// presets give each style family its own (`preset(words:)`, `preset(style:)`, `preset(for:)`), and a
/// richer style description may build one directly.
public struct TextureSpec: Equatable, Hashable, Sendable {
    /// The reverb of the shared room (`MasterFX.space`): dry is the small generated room (a tight
    /// 0.45 s), room the app's classic room (about a second), hall and plate the long generated tails.
    public enum Space: String, CaseIterable, Sendable { case dry, room, hall, plate }
    /// A quiet sustained layer under the parts. Acoustic styles never get the synth pad.
    public enum Bed: String, CaseIterable, Sendable { case none, strings, organ, pad }
    /// How much the song swells: flat (no crescendos), gentle or strong.
    public enum Arc: String, CaseIterable, Sendable { case flat, gentle, strong }
    /// How a horn section articulates: held, joined notes or short stabs.
    public enum Horns: String, CaseIterable, Sendable { case longTones, stabs }

    public var space: Space
    /// The chords' send to the shared room, 0…1, as wet as the classic room would be. The song gets
    /// the studio room nearest to it (dry 0.08, a little 0.18, spacious 0.30 for the chords; the
    /// other roles follow the room's table); a hall or a plate lifts the sends (`Texture.lift`).
    public var send: Double
    /// 0…1: how far the parts sit from the centre (1: chords 0.4 to one side, the lead 0.3 and the
    /// bed 0.15 to the other; drums, bass and a sung guide stay in the middle).
    public var width: Double
    /// How the chord track spreads its chords.
    public var voicing: ChordVoicing
    public var bed: Bed
    /// Choruses play the lead with its octave and the bed with a voice more.
    public var chorusDoubling: Bool
    public var arc: Arc
    public var horns: Horns
    /// Voices of a brass lead: 1 (one line), 2 (a third or a sixth under it) or 3 (a triad under it).
    public var hornVoices: Int
    /// A bowed lead (cello, violin, strings) plays long, joined notes.
    public var legato: Bool
    /// 84: the background the words ask for or refuse (`BackgroundWish`); it wins over the style's bed.
    public var background = BackgroundWish()

    public init(space: Space = .room, send: Double = 0.18, width: Double = 0.6, voicing: ChordVoicing = .spread, bed: Bed = .none,
                chorusDoubling: Bool = true, arc: Arc = .gentle, horns: Horns = .longTones, hornVoices: Int = 3, legato: Bool = true) {
        self.space = space; self.send = min(1, max(0, send.isFinite ? send : 0)); self.width = min(1, max(0, width.isFinite ? width : 0))
        self.voicing = voicing; self.bed = bed; self.chorusDoubling = chorusDoubling; self.arc = arc; self.horns = horns
        self.hornVoices = min(3, max(1, hornVoices)); self.legato = legato
    }

    /// The studio room whose chord send is nearest to `send`.
    public var room: StudioRoom { send < 0.13 ? .dry : send < 0.24 ? .little : .spacious }

    /// The space the shared room plays (nil: the classic room).
    public var reverbSpace: ReverbSpace? {
        switch space {
        case .dry: .room
        case .room: nil
        case .hall: .hall
        case .plate: .plate
        }
    }
}

// MARK: Presets

public extension TextureSpec {
    /// The texture of the style the words name: a sub-family the style table does not tell apart
    /// (modern and British jazz, minimalism), else the style band's (`StyleBand.band(for:)`), else the
    /// genre's, else the default.
    static func preset(words: String) -> TextureSpec {
        let genre = RulesBackingComposer.genre(for: words)
        if let family = family(words), let spec = preset(style: family) { return spec.reading(words) }
        if let band = StyleBand.band(for: words), let spec = preset(style: band.id) { return spec.reading(words) }
        return preset(for: genre).reading(words)
    }

    /// 84: the spec with the background the words ask for or refuse.
    internal func reading(_ words: String) -> TextureSpec {
        var spec = self
        spec.background = BackgroundWish(words)
        return spec
    }

    /// A genre's texture (the default when the genre is not known).
    static func preset(for genre: BeatPreset.Genre?) -> TextureSpec {
        genre.flatMap { preset(style: $0.rawValue) } ?? TextureSpec()
    }

    /// The texture of a style id: a `StyleBand` style ("bossa", "big-band"), a genre's raw value, or
    /// one of the sub-families `family(_:)` reads ("modern-jazz", "minimalism"); nil for an unknown id.
    /// Styles a plate would suit (jazz, lo-fi, pop, R&B) stay in the classic room: measured, the
    /// generated plate returns about 7 dB less than the classic room, and the sends the mixer offers
    /// cannot win all of it back (side/mid 3.6 dB narrower on a jazz song). The hall goes where its
    /// long tail matters (modern jazz, minimalism, ballads, film, classical, ambient), with lifted sends.
    static func preset(style id: String) -> TextureSpec? {
        // 74: a band split out of an older one (hard rock, metal, nu-metal, grunge… from punk) is dressed like it.
        switch StyleBand.textureAlias[id] ?? id {
        // Jazz: drop-2 keys in the classic room; the modern and British sound in fourths in a hall. 84: no jazz band, no
        // minimalist, no acoustic or handpan song gets a held layer unless the words ask for one (`BackgroundWish`).
        case "jazz": TextureSpec(space: .room, send: 0.26, width: 0.6, voicing: .drop2, chorusDoubling: false)
        case "jazz-trio": TextureSpec(space: .hall, send: 0.26, width: 0.55, voicing: .drop2, chorusDoubling: false)
        case "big-band": TextureSpec(space: .room, send: 0.26, width: 0.75, voicing: .drop2, arc: .strong)
        case "modern-jazz": TextureSpec(space: .hall, send: 0.30, width: 0.75, voicing: .quartal)
        case "minimalism": TextureSpec(space: .hall, send: 0.30, width: 0.8, voicing: .cluster)
        case "bossa": TextureSpec(space: .room, send: 0.20, width: 0.6, voicing: .drop2, bed: .strings, chorusDoubling: false)
        case "latin": TextureSpec(space: .room, send: 0.16, width: 0.7, voicing: .spread, arc: .strong, horns: .stabs)
        case "funk": TextureSpec(space: .room, send: 0.12, width: 0.7, voicing: .drop2, horns: .stabs)
        case "gospel": TextureSpec(space: .room, send: 0.26, width: 0.7, voicing: .spread, arc: .strong)
        case "blues": TextureSpec(space: .room, send: 0.16, width: 0.6, voicing: .drop2, bed: .organ, chorusDoubling: false)
        case "reggae": TextureSpec(space: .room, send: 0.16, width: 0.65, voicing: .close, chorusDoubling: false)
        // Ballads and orchestral styles: open voicings in a long hall, strings under the band.
        case "ballad": TextureSpec(space: .hall, send: 0.28, width: 0.7, voicing: .spread, bed: .strings)
        case "rock-ballad": TextureSpec(space: .hall, send: 0.24, width: 0.75, voicing: .spread, bed: .strings, arc: .strong)
        case "cinematic": TextureSpec(space: .hall, send: 0.32, width: 0.85, voicing: .spread, bed: .strings, arc: .strong)
        case "classical": TextureSpec(space: .hall, send: 0.30, width: 0.7, voicing: .spread, chorusDoubling: false)
        case "chillout": TextureSpec(space: .hall, send: 0.30, width: 0.8, voicing: .spread, bed: .pad)
        case "ambient": TextureSpec(space: .hall, send: 0.34, width: 0.85, voicing: .cluster, bed: .pad, chorusDoubling: false)
        case "tango": TextureSpec(space: .room, send: 0.20, width: 0.6, voicing: .spread, arc: .strong)
        case "celtic": TextureSpec(space: .hall, send: 0.22, width: 0.6, voicing: .spread)
        // 84: two guitars in the desert ring in a long hall, with nothing held under them (they were dressed as a chillout).
        case "desert-western": TextureSpec(space: .hall, send: 0.30, width: 0.8, voicing: .spread)
        // Guitar bands: the strum keeps its guitar shapes, a tight room.
        case "folk", "country", "flamenco": TextureSpec(space: .room, send: 0.16, width: 0.55, voicing: .spread, chorusDoubling: id != "folk")
        case "indie": TextureSpec(space: .room, send: 0.20, width: 0.65, voicing: .spread)
        case "punk": TextureSpec(space: .room, send: 0.10, width: 0.7, voicing: .close, arc: .strong)
        case "rock": TextureSpec(space: .room, send: 0.14, width: 0.75, voicing: .close, arc: .strong)
        // Hip-hop: tight and dry, the low end in the middle.
        case "trap", "drill", "phonk": TextureSpec(space: .dry, send: 0.08, width: 0.55, voicing: id == "trap" ? .spread : .close)
        case "boomBap": TextureSpec(space: .room, send: 0.12, width: 0.55, voicing: .drop2, chorusDoubling: false)
        case "westCoast": TextureSpec(space: .room, send: 0.12, width: 0.6, voicing: .spread, chorusDoubling: false)
        case "lofi": TextureSpec(space: .room, send: 0.28, width: 0.6, voicing: .drop2, chorusDoubling: false)
        case "rnb": TextureSpec(space: .room, send: 0.22, width: 0.7, voicing: .drop2, bed: .pad)
        case "pop": TextureSpec(space: .room, send: 0.20, width: 0.7, voicing: .spread, bed: .pad)
        // Electronic: wide and clean; techno and chiptune stay flat and dry.
        case "house", "edm": TextureSpec(space: .room, send: 0.18, width: 0.75, voicing: .spread)
        case "garage", "afro": TextureSpec(space: .room, send: 0.16, width: 0.7, voicing: .spread)
        case "synthwave": TextureSpec(space: .hall, send: 0.26, width: 0.8, voicing: .spread, arc: .strong)
        case "techno": TextureSpec(space: .dry, send: 0.10, width: 0.7, voicing: .close, chorusDoubling: false, arc: .flat)
        case "chiptune": TextureSpec(space: .dry, send: 0.06, width: 0.5, voicing: .close, chorusDoubling: false, arc: .flat)
        case "dnb", "bass", "reggaeton", "jersey", "electro": TextureSpec(space: .dry, send: 0.10, width: 0.65, voicing: .spread)
        // A handpan, a kalimba or a guitar rings by itself: a little room (spacious smeared it).
        case "world": TextureSpec(space: .room, send: 0.18, width: 0.65, voicing: .spread, chorusDoubling: false)
        case "acoustic": TextureSpec(space: .room, send: 0.16, width: 0.6, voicing: .spread, chorusDoubling: false)
        default: nil
        }
    }

    /// Sub-families the style table does not tell apart, by phrase (a word ending in "*" may start a
    /// longer word). A richer style description will replace this reading.
    internal static let families: [(keys: [String], id: String)] = [
        (["british jazz", "uk jazz", "london jazz", "modern jazz", "contemporary jazz", "nordic jazz", "chamber jazz", "spiritual jazz", "ecm",
          "британск* джаз*", "английск* джаз*", "современн* джаз*", "камерн* джаз*", "лондонск* джаз*", "модерн джаз*"], "modern-jazz"),
        (["minimalism", "minimalist", "minimal music", "neoclassical", "neo classical", "минимализм*", "минималист*", "неоклассик*"], "minimalism"),
    ]

    /// The sub-family the words name ("modern-jazz", "minimalism"), or nil.
    static func family(_ text: String) -> String? {
        let words = RulesBackingComposer.positiveGenreWords(text)
        for index in words.indices {
            let tail = Array(words[index...])
            if let match = families.first(where: { entry in entry.keys.contains { StyleBand.starts(tail, key: $0) } }) { return match.id }
        }
        return nil
    }
}

// MARK: - Writing it into a song

public enum Texture {
    /// On in the app and in tests; off under UI tests unless `--sound-defaults=59` (as `StyleBand`), so
    /// the songs older UI tests make keep their notes.
    public static var enabled: Bool { Build59Launch.current.genreInstruments && !bypassed }
    /// Tests: the song as the generators made it before the texture (the "before" of a measurement).
    @TaskLocal static var bypassed = false

    /// What a generator wrote, so the texture touches only that.
    public struct Scope: Sendable {
        /// The parts the generator wrote (nil: every part).
        public var sections: Set<UUID>?
        /// Parts whose chords stay exactly as the musician wrote them (velocities included).
        public var keptChords: Set<UUID>
        /// Tracks whose notes the generator wrote and may shape (nil: every unlocked track).
        public var tracks: Set<UUID>?
        /// The generator made the whole song: every centred track gets its place, the room its space.
        public var mix: Bool
        /// A bed track may be added.
        public var bed: Bool
        /// 74: accompaniment only (chords, a beat and a quiet bed): the bed is added although no melody plays, and softer.
        public var accompanimentOnly = false
        /// A sung guide: it stays in the middle and is never doubled or harmonized.
        public var vocal: UUID?
        public init(sections: Set<UUID>? = nil, keptChords: Set<UUID> = [], tracks: Set<UUID>? = nil, mix: Bool = true, bed: Bool = true, vocal: UUID? = nil) {
            self.sections = sections; self.keptChords = keptChords; self.tracks = tracks; self.mix = mix; self.bed = bed; self.vocal = vocal
        }
        /// A whole song a generator made from nothing.
        public static let song = Scope()
    }

    /// Writes `spec` into `project` within `scope`. A song the result would not validate stays as it was.
    public static func apply(_ spec: TextureSpec, to project: inout Project, scope: Scope = .song) {
        guard enabled, project.length > 0 else { return }
        let before = project
        // A handpan (or a song kept to a handpan's layout) rings on by itself: the classic room, a
        // little of it, whatever the style says ("ambient with a handpan" included; build 65).
        var spec = spec
        if rings(project) {
            spec.space = .room; spec.send = min(spec.send, 0.18)
            if !scope.accompanimentOnly { spec.bed = .none }   // 84: nothing held under it, unless the words ask for it
        }
        voice(spec, in: &project, scope: scope)
        shapeLead(spec, in: &project, scope: scope)
        let bed = scope.bed ? addBed(spec, to: &project, standalone: scope.accompanimentOnly) : nil
        swell(spec, in: &project, scope: scope)
        place(spec, in: &project, scope: scope, bed: bed)
        room(spec, in: &project, scope: scope)
        project.removeUnusedPatterns()
        if (try? project.validate()) == nil { project = before }
    }

    /// The backing composer's texture (`ClaudeBacking.candidate`): the parts it wrote, the tracks it
    /// added, the whole mix for a new form. A caller that writes the melody after it (the whole song's
    /// guide) adds the bed itself, after the melody, so the bed never takes the lead's place.
    /// 66: `spec`, when given, replaces the words' preset (the style profile's texture).
    public static func arrange(_ project: inout Project, words: String, before: Project, written: [UUID], kept: Set<UUID>,
                               form: BackingBrief.Form, addsLead: Bool, accompanimentOnly: Bool = false, spec: TextureSpec? = nil) {
        var tracks = AudibleArrangement.added(project, since: before)
        if let chords = project.tracks.first(where: { $0.role == .harmony }), chords.locked != true { tracks.insert(chords.id) }
        var scope = Scope(sections: Set(written), keptChords: kept, tracks: tracks, mix: form == .free, bed: addsLead || accompanimentOnly)
        scope.accompanimentOnly = accompanimentOnly
        var chosen = spec ?? TextureSpec.preset(words: words)
        // 74: a quiet background is part of what was asked: a style with no bed still gets a soft one.
        if accompanimentOnly, chosen.bed == .none { chosen.bed = .pad }
        apply(chosen, to: &project, scope: scope)
    }

    // MARK: Parts

    /// The chords play a handpan, or the song keeps to a handpan's layout.
    static func rings(_ project: Project) -> Bool {
        project.scale?.layout != nil || project.tracks.contains { $0.role == .harmony && $0.studioSound == "hang" }
    }

    /// Each part's role in the song's shape (intro, verse, chorus…).
    static func partRoles(_ project: Project) -> [ArrangementDynamics.Role] {
        project.sections.enumerated().map { ArrangementDynamics.role(of: $0.element, index: $0.offset, count: project.sections.count) }
    }

    static func inScope(_ section: Section, _ scope: Scope) -> Bool { scope.sections?.contains(section.id) ?? true }

    static func shapes(_ track: Track, _ scope: Scope) -> Bool {
        track.locked != true && track.id != scope.vocal && (scope.tracks?.contains(track.id) ?? true)
    }

    static func instrument(_ track: Track) -> InstrumentEntry? { InstrumentCatalog.entry(track.studioSound) }

    /// Bowed strings: a cello, a violin, a section held with the bow (not pizzicato or spiccato).
    static func bowed(_ track: Track) -> Bool {
        guard let entry = instrument(track), entry.family == .strings else { return false }
        return !entry.id.contains("pizz") && !entry.id.contains("spiccato") && !entry.id.contains("tremolo")
    }

    // MARK: Voicing

    /// Every part the generator wrote plays the style's voicing (a locked chord track keeps its sound).
    static func voice(_ spec: TextureSpec, in project: inout Project, scope: Scope) {
        guard let chords = project.tracks.firstIndex(where: { $0.role == .harmony }), project.tracks[chords].locked != true else { return }
        let articulation = articulation(spec, chords: project.tracks[chords])
        for index in project.sections.indices where inScope(project.sections[index], scope) {
            var backing = project.sections[index].backing ?? SectionBacking()
            backing.voicing = spec.voicing
            if let articulation, let texture = backing.texture, articulation.replaces.contains(texture) {
                backing.texture = backing.energy == .calm ? articulation.calm : articulation.texture
            }
            project.sections[index].backing = backing.stored
        }
        // A whole song a generator wrote: the close voicings it stored with its chords (the sketch
        // composer's one octave from C4, the track builder's) give way to the style's. A backing on
        // the musician's song never clears a voicing.
        guard scope.sections == nil, shapes(project.tracks[chords], scope) else { return }
        let ids = Set(project.tracks[chords].clips.flatMap { [$0.patternID] + ($0.variants ?? []) })
        let shared = Set(project.tracks.indices.filter { $0 != chords }.flatMap { project.tracks[$0].clips.flatMap { [$0.patternID] + ($0.variants ?? []) } })
        for index in project.patterns.indices where ids.contains(project.patterns[index].id) && !shared.contains(project.patterns[index].id) {
            project.patterns[index].chords = project.patterns[index].chords.map { event in
                var freed = event
                freed.chord.voicedNotes = nil
                return freed
            }
        }
    }

    /// How a section of bowed strings or brass plays the chords: bowed strings and long-tone horns
    /// hold them (a soft pad in calm parts) instead of a keyboard's broken chords, arpeggios, strums
    /// or stabs; stab horns punch them instead of breaking or strumming them. Nil for other instruments.
    static func articulation(_ spec: TextureSpec, chords: Track) -> (replaces: Set<ChordTexture>, texture: ChordTexture, calm: ChordTexture)? {
        let short: Set<ChordTexture> = [.broken, .arpeggio, .strum]
        if bowed(chords) && spec.legato { return (short.union([.pulse, .offbeat]), .sustain, .pad) }
        guard instrument(chords)?.family == .brass else { return nil }
        return spec.horns == .longTones ? (short.union([.pulse, .offbeat]), .sustain, .pad) : (short, .pulse, .pulse)
    }

    // MARK: The lead: a horn section, bowed legato, chorus octaves, its arc

    static let eighth = barTicks / 8

    static func shapeLead(_ spec: TextureSpec, in project: inout Project, scope: Scope) {
        guard let lead = InstrumentTargets.melodies(project).first, shapes(project.tracks[lead], scope) else { return }
        let track = project.tracks[lead]
        let entry = instrument(track)
        let brass = entry?.family == .brass
        // 84: only a section plays in voices; a solo trumpet, a flute or a violin plays one note at a time.
        let horns = brass && isSection(entry) ? spec.hornVoices : 1
        let doubles = entry.map { isSection($0) || ![.brass, .woodwinds, .strings].contains($0.family) } ?? true
        let legato = (bowed(track) && spec.legato) || (brass && spec.horns == .longTones)
        let roles = partRoles(project)
        let timeline = ChordTones.timeline(project)
        let scale = project.pitchClasses
        let range = entry?.range ?? 0...127
        for (index, section) in project.sections.enumerated() where inScope(section, scope) && section.start % barTicks == 0 && section.length % barTicks == 0 {
            let bars = (section.start / barTicks)...((section.start + section.length) / barTicks - 1)
            var notes = MelodyWriting.notes(project, track: lead, bars: bars)
            guard !notes.isEmpty else { continue }
            if legato { notes = joined(notes, end: section.length, merge: bowed(track)) }
            if brass && spec.horns == .stabs { notes = notes.map { var note = $0; note.duration = min(note.duration, eighth - 30); return note } }
            if horns > 1 { notes = hornSection(notes, voices: horns, start: section.start, timeline: timeline, scale: scale, range: range) }
            if spec.chorusDoubling, doubles, roles[index] == .chorus, horns < 3 { notes = doubled(notes, range: range) }
            notes = arc(notes, spec: spec, role: roles[index], next: roles.indices.contains(index + 1) ? roles[index + 1] : nil, length: section.length)
            MelodyWriting.write(notes, track: lead, bars: bars, in: &project)
        }
    }

    /// A recorded section of players, which can sound a chord; every other wind and bowed instrument of the catalog plays one line.
    static func isSection(_ entry: InstrumentEntry?) -> Bool {
        guard let entry else { return false }
        return ["section", "strings-", "violins", "violas", "cellos", "choir"].contains { entry.id.contains($0) }
    }

    /// Long, joined notes: each note holds until the next one starts when the gap is an eighth or less
    /// (a bow change; 84: a longer one is a rest the line was given), and a bowed line ties a repeated pitch into one note.
    static func joined(_ notes: [NoteEvent], end: Int, merge: Bool) -> [NoteEvent] {
        var sorted = notes.sorted { $0.tick == $1.tick ? $0.pitch > $1.pitch : $0.tick < $1.tick }
        let onsets = Array(Set(sorted.map(\.tick))).sorted()
        for index in sorted.indices {
            guard let next = onsets.first(where: { $0 > sorted[index].tick }) else { continue }
            let gap = next - (sorted[index].tick + sorted[index].duration)
            if gap >= 0 && gap <= eighth { sorted[index].duration = next - sorted[index].tick }
        }
        guard merge else { return sorted }
        var result: [NoteEvent] = []
        for note in sorted {
            if let last = result.indices.last, result[last].pitch == note.pitch, result[last].tick + result[last].duration == note.tick,
               !sorted.contains(where: { $0.tick == note.tick && $0.pitch != note.pitch }) {
                result[last].duration = min(end - result[last].tick, result[last].duration + note.duration)
                continue
            }
            result.append(note)
        }
        return result
    }

    /// A horn section under the lead: a third (or the chord tone nearest a third) below the top line,
    /// and for three horns the next chord tone below that, so the section plays close triads in the
    /// chord; a note off the chord moves in parallel through the scale. Voices stay in the instrument.
    static func hornSection(_ notes: [NoteEvent], voices: Int, start: Int, timeline: [ChordTones.Span], scale: Set<Int>, range: ClosedRange<Int>) -> [NoteEvent] {
        var result = notes
        let tops = Dictionary(grouping: notes, by: \.tick).compactMapValues { $0.max { $0.pitch < $1.pitch } }
        for tick in tops.keys.sorted() {
            guard let top = tops[tick] else { continue }
            let span = ChordTones.span(at: start + tick, in: timeline)
            let tones = span.map { ChordTones.highlight($0.chord).tones } ?? []
            func below(_ pitch: Int) -> Int {
                if !tones.isEmpty, tones.contains(((pitch % 12) + 12) % 12), let tone = HarmonyWriter.chordTone(lead: pitch, tones: tones, range: 3...5, up: false) { return tone }
                return HarmonyWriter.diatonic(pitch, steps: 2, up: false, classes: scale)
            }
            var pitch = top.pitch
            for voice in 1..<voices {
                pitch = below(pitch)
                guard range.contains(pitch), pitch < top.pitch, !result.contains(where: { $0.tick == tick && $0.pitch == pitch }) else { break }
                var note = top
                note.id = UUID(); note.pitch = pitch; note.syllable = nil
                note.velocity = max(1, top.velocity - 6 * voice)
                result.append(note)
            }
        }
        return result.sorted { $0.tick == $1.tick ? $0.pitch < $1.pitch : $0.tick < $1.tick }
    }

    /// The top line again an octave away (below a high line, above a low one), a little softer.
    static func doubled(_ notes: [NoteEvent], range: ClosedRange<Int>) -> [NoteEvent] {
        var result = notes
        let tops = Dictionary(grouping: notes, by: \.tick).compactMapValues { $0.max { $0.pitch < $1.pitch } }
        for tick in tops.keys.sorted() {
            guard let top = tops[tick] else { continue }
            let pitch = top.pitch >= 72 ? top.pitch - 12 : top.pitch + 12
            guard range.contains(pitch), (0...127).contains(pitch), !result.contains(where: { $0.tick == tick && $0.pitch == pitch }) else { continue }
            var note = top
            note.id = UUID(); note.pitch = pitch; note.syllable = nil; note.expression = nil
            note.velocity = max(1, top.velocity - 16)
            result.append(note)
        }
        return result.sorted { $0.tick == $1.tick ? $0.pitch < $1.pitch : $0.tick < $1.tick }
    }

    // MARK: The arc

    /// Velocity offset of a part by its role: the verse holds back, the chorus opens up.
    static func offset(_ role: ArrangementDynamics.Role, arc: TextureSpec.Arc) -> Int {
        let base: Int = switch role {
        case .intro, .outro: -8
        case .verse: -4
        case .preChorus: 0
        case .chorus: 6
        case .bridge: -6
        case .keep: 0
        }
        switch arc {
        case .flat: return 0
        case .gentle: return base
        case .strong: return base * 3 / 2
        }
    }

    /// The crescendo's last bar before a chorus: 0 at its start, `top` at its end.
    static func ramp(_ tick: Int, length: Int, top: Int) -> Int {
        let start = max(0, length - barTicks)
        guard tick >= start else { return 0 }
        return Int((Double(tick - start) / Double(barTicks) * Double(top)).rounded())
    }

    static func rampTop(_ arc: TextureSpec.Arc) -> Int { arc == .strong ? 14 : arc == .gentle ? 9 : 0 }

    /// Notes of a part with its role's offset and, before a chorus, a crescendo over the last bar.
    static func arc(_ notes: [NoteEvent], spec: TextureSpec, role: ArrangementDynamics.Role, next: ArrangementDynamics.Role?, length: Int) -> [NoteEvent] {
        guard spec.arc != .flat else { return notes }
        let lift = offset(role, arc: spec.arc)
        let build = next == .chorus && role != .chorus
        return notes.map { note in
            var shaped = note
            shaped.velocity = min(127, max(1, note.velocity + lift + (build ? ramp(note.tick, length: length, top: rampTop(spec.arc)) : 0)))
            return shaped
        }
    }

    /// Into each chorus: the drums fill and crash (a part that has its own transition keeps it), and
    /// the chords the generator wrote in the bar before it lean in.
    static func swell(_ spec: TextureSpec, in project: inout Project, scope: Scope) {
        guard spec.arc != .flat else { return }
        let roles = partRoles(project)
        let drums = project.tracks.firstIndex { $0.role == .drums }
        let chords = project.tracks.firstIndex { $0.role == .harmony }
        for index in project.sections.indices.dropLast() where inScope(project.sections[index], scope) && roles[index + 1] == .chorus && roles[index] != .chorus {
            let section = project.sections[index]
            if let drums, project.tracks[drums].locked != true, section.transition == nil, section.length >= barTicks,
               !Arrangement.materialize(project, track: project.tracks[drums], section: section).drums.isEmpty {
                project.sections[index].transition = SectionTransition(fill: spec.arc == .strong ? .roll : .snare, beats: spec.arc == .strong ? 4 : 2, crash: true)
            }
            guard let chords, shapes(project.tracks[chords], scope), !scope.keptChords.contains(section.id) else { continue }
            var pattern = Arrangement.materialize(project, track: project.tracks[chords], section: section)
            let last = max(0, section.length - barTicks)
            guard pattern.chords.contains(where: { $0.tick >= last }) else { continue }
            pattern.chords = pattern.chords.map { event in
                guard event.tick >= last else { return event }
                var lifted = event
                lifted.velocity = min(127, (event.velocity ?? 88) + rampTop(spec.arc))
                return lifted
            }
            BeatMachine.place(pattern, on: chords, section: section, in: &project)
        }
    }

    // MARK: The bed

    /// The instrument a bed plays: the first the app plays from its own recordings, or the synth pad.
    static func bedSound(_ bed: TextureSpec.Bed) -> StyleBand.Sound? {
        let ids: [String] = switch bed {
        case .none: []
        case .strings: ["strings-ensemble", "violins", "cellos"]
        case .organ: ["organ-drawbar"]
        case .pad: []
        }
        if bed == .pad { return .synth("Warm pad") }
        return ids.first { StyleBand.available($0, role: .melody) }.map(StyleBand.Sound.instrument)
    }

    /// The bed a song gets: the synth pad only where the chords play a synth; an acoustic band gets
    /// strings instead.
    static func bed(_ bed: TextureSpec.Bed, in project: Project) -> TextureSpec.Bed {
        guard bed == .pad, let chords = project.tracks.first(where: { $0.role == .harmony }) else { return bed }
        let synth = chords.studioSound.flatMap(InstrumentCatalog.entry).map { $0.family == .synth } ?? (chords.synth != nil)
        return synth ? .pad : .strings
    }

    /// 84: the bed `spec` gets in this song: the one the words name (a synth pad also over a guitar), else the style's; never
    /// one they refuse ("no synth": strings hold the pad's notes; "no strings": nothing does).
    static func bed(for spec: TextureSpec, in project: Project) -> TextureSpec.Bed {
        let wish = spec.background
        let chosen = wish.named ?? bed(wish.asked && spec.bed == .none ? .pad : spec.bed, in: project)
        guard wish.refused.contains(chosen) else { return chosen }
        return chosen == .pad && !wish.refused.contains(.strings) ? .strings : .none
    }

    /// True when the chords already sustain (strings, voices, an organ, an accordion or a pad), or a
    /// track already plays the bed's instrument: no bed is added on top. 84: one the words ask for (`asked`) is.
    static func sustains(_ project: Project, sound: StyleBand.Sound, asked: Bool = false) -> Bool {
        if case .instrument(let id) = sound, project.tracks.contains(where: { $0.studioSound == id }) { return true }
        guard !asked, let chords = project.tracks.first(where: { $0.role == .harmony }) else { return false }
        if let entry = instrument(chords) {
            return entry.family == .strings || entry.family == .voices || entry.id.hasPrefix("organ") || entry.id == "accordion"
        }
        return chords.synth.map { $0.attack >= 0.2 } ?? false
    }

    /// A quiet sustained layer on a new melody track after the lead: each chord held in an open
    /// voicing above the bass (three voices, four with its octave in a chorus when the style doubles),
    /// softest in the intro and outro, fuller in the chorus, and swelling into it beat by beat. Only
    /// with a lead already in place (the bed never becomes the song's melody) and room for a track. 84: one the words ask
    /// for plays without a lead too.
    @discardableResult
    static func addBed(_ spec: TextureSpec, to project: inout Project, standalone: Bool = false) -> UUID? {
        let asked = spec.background.asked
        guard project.tracks.count < 8, standalone || asked || !InstrumentTargets.melodies(project).isEmpty,
              let sound = bedSound(bed(for: spec, in: project)), !sustains(project, sound: sound, asked: asked) else { return nil }
        let timeline = ChordTones.timeline(project)
        guard !timeline.isEmpty, project.sections.allSatisfy({ $0.start % barTicks == 0 && $0.length % barTicks == 0 }) else { return nil }
        let hasBass = InstrumentTargets.track(for: .bass, in: project) != nil
        let roles = partRoles(project)
        let scale = project.pitchClasses
        let register = 50...79
        var grown = project
        guard (try? grown.addMelody(name: bedName(sound))) != nil else { return nil }
        let bed = grown.tracks.count - 1
        // 84: the octave on top only where the instrument was recorded.
        var highest = 91
        switch sound {
        case .instrument(let id):
            guard (try? grown.setInstrument(id, track: bed)) != nil else { return nil }
            highest = min(highest, InstrumentCatalog.entry(id)?.range.upperBound ?? highest)
        case .synth(let preset): grown.tracks[bed].synth = SynthPatch.presets.first { $0.name == preset }?.patch
        }
        for (index, section) in grown.sections.enumerated() {
            let range = section.start..<(section.start + section.length)
            // Chords inside the part, a chord held over several spans tied into one.
            var spans: [(start: Int, end: Int, chord: Chord)] = []
            for span in timeline where span.range.overlaps(range) {
                let start = max(span.range.lowerBound, range.lowerBound) - section.start, end = min(span.range.upperBound, range.upperBound) - section.start
                if let last = spans.last, last.chord == span.chord, last.end == start { spans[spans.count - 1].end = end }
                else { spans.append((start, end, span.chord)) }
            }
            guard !spans.isEmpty else { continue }
            let voicings = VoiceLeading.voicings(spans.map(\.chord), style: .spread, register: register, scale: scale)
            let role = roles[index]
            let full = spec.chorusDoubling && role == .chorus
            let base = 50 + offset(role, arc: spec.arc == .flat ? .gentle : spec.arc) + (full ? 4 : 0) - (standalone ? 8 : 0)
            let build = spec.arc != .flat && roles.indices.contains(index + 1) && roles[index + 1] == .chorus && role != .chorus
            var notes: [NoteEvent] = []
            for (position, span) in spans.enumerated() {
                var pitches = (voicings[position] ?? span.chord.notes).sorted()
                if hasBass, pitches.count >= 4 { pitches.removeFirst() }
                if full, let top = pitches.last, top + 12 <= highest { pitches.append(top + 12) }
                // Into a chorus the bed is bowed again on each beat of the last bar, louder each time.
                let lastBar = max(span.start, section.length - barTicks)
                var cuts = [span.start]
                if build, span.end > lastBar { cuts += stride(from: lastBar, to: span.end, by: barTicks / 4).filter { $0 > span.start } }
                for (cut, from) in cuts.enumerated() {
                    let to = cut + 1 < cuts.count ? cuts[cut + 1] : span.end
                    let velocity = base + (build ? ramp(from, length: section.length, top: rampTop(spec.arc) + 4) : 0)
                    notes += pitches.map { NoteEvent(tick: from, duration: max(1, to - from), pitch: $0, velocity: min(127, max(1, velocity))) }
                }
            }
            let bars = (section.start / barTicks)...((section.start + section.length) / barTicks - 1)
            MelodyWriting.write(notes, track: bed, bars: bars, in: &grown)
        }
        // The level table (engineer B) gives the bed its layer level; it plays its own recording.
        let id = grown.tracks[bed].id
        AudibleArrangement.voice(&grown, tracks: [id])
        AudibleArrangement.balance(&grown, tracks: [id])
        project = grown
        return id
    }

    /// True for the quiet bed a texture added under the parts (`addBed`): a melody track named after
    /// one of the bed sounds. Lists of a band's own parts leave it out.
    public static func isBed(_ track: Track) -> Bool {
        guard track.role == .melody else { return false }
        if track.studioSound == TanpuraDrone.sound { return true }   // 80
        return [TextureSpec.Bed.strings, .organ, .pad].contains { bed in
            guard let sound = bedSound(bed) else { return false }
            return track.name == bedName(sound) && (track.studioSound != nil || track.synth != nil)
        }
    }

    /// 84: the note that names a layer the app added by itself («лишний фон»: nobody was told where it came from).
    static func note(for bed: Track) -> String {
        String(format: NSLocalizedString("Added a quiet background: %@ (write “no background” to leave it out).", comment: "Backing note"),
               InstrumentCatalog.entry(bed.studioSound)?.localizedTitle ?? bed.name ?? NSLocalizedString("Warm pad", comment: "Synth preset"))
    }

    /// The name of a bed track: its instrument's title, or the synth preset's.
    static func bedName(_ sound: StyleBand.Sound) -> String {
        switch sound {
        case .instrument(let id): InstrumentCatalog.entry(id)?.localizedTitle ?? id
        case .synth(let preset): NSLocalizedString(preset, comment: "Synth preset")
        }
    }

    // MARK: The stereo field and the room

    /// The pan of each part at the spec's width: the chords to one side (keys left; guitar and brass
    /// right), the lead and the bed to the other, drums, bass and a sung guide in the middle; other
    /// melody layers spread wide, alternating. Only tracks still in the middle move, so a pan the
    /// musician (or the track builder's echoes) set stays; without the whole mix, only the tracks
    /// this generator added.
    static func place(_ spec: TextureSpec, in project: inout Project, scope: Scope, bed: UUID?) {
        let chords = project.tracks.first { $0.role == .harmony }
        let family = chords.flatMap(instrument)?.family
        let side: Double = family == .guitar || family == .plucked || family == .brass ? 1 : -1
        let width = spec.width
        var layer = 0
        for index in project.tracks.indices {
            let track = project.tracks[index]
            guard track.locked != true, track.pan == 0, scope.mix || track.id == bed || (scope.tracks?.contains(track.id) ?? true) else { continue }
            let pan: Double
            if track.id == scope.vocal { pan = 0 }
            else {
                switch AudibleArrangement.part(of: index, in: project) {
                case .drums, .bass: pan = 0
                case .chords: pan = side * 0.4 * width
                case .lead: pan = -side * 0.3 * width
                case .layer:
                    if track.id == bed { pan = -side * 0.15 * width }
                    else { layer += 1; pan = (layer % 2 == 1 ? side : -side) * 0.5 * width }
                }
            }
            project.tracks[index].pan = (pan * 100).rounded() / 100
        }
    }

    /// How much more a part sends to a generated space to stay as wet as in the classic room
    /// (`MasterFX.space` nil). Measured offline on a British-jazz song (`Build65TextureTests`): at the
    /// same sends the hall and the plate return about 7 dB less than the classic room (their
    /// convolution enters at 0.35 with unit energy), the small room about 3 dB less, which a tight
    /// style wants. Twice and a bit brings the hall and the plate back to the classic room's level.
    static func lift(_ space: ReverbSpace?) -> Double { space == .hall || space == .plate ? 2.2 : 1 }

    /// The mixer's reverb sends (Small, Medium, Large): a part's own send is one of them.
    static let mixerSends = [0.15, 0.3, 0.5]

    /// The studio room nearest the spec's send and its space, for a whole new song only (a backing on
    /// the musician's song keeps their room). In a hall or a plate, with the studio on, each part
    /// without a send of its own sends about `lift` times its room send (the mixer's step nearest to
    /// it), so the longer tail comes without a drier mix; the bass stays dry. These are ordinary track
    /// sends the mixer shows and changes.
    static func room(_ spec: TextureSpec, in project: inout Project, scope: Scope) {
        guard scope.mix else { return }
        var fx = project.masterFX ?? MasterFX()
        fx.space = spec.reverbSpace
        project.masterFX = fx
        guard project.studioMix != nil else { return }
        project.studioMix?.room = spec.room
        let lift = lift(spec.reverbSpace)
        guard lift > 1 else { return }
        for index in project.tracks.indices where project.tracks[index].locked != true && (project.tracks[index].dynamics?.reverbSend ?? 0) == 0 {
            let send = project.roomSend(track: index)
            guard send > 0 else { continue }
            var dynamics = project.tracks[index].dynamics ?? TrackDynamics()
            let wanted = send * lift
            dynamics.reverbSend = mixerSends.min { abs($0 - wanted) < abs($1 - wanted) } ?? send
            project.tracks[index].dynamics = dynamics
        }
    }
}
