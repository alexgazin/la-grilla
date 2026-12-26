import Foundation

/// 57 · One change the AI (or a rule) proposes, in a flat shape any task can return. Parts and
/// bars count from 1; unused fields are 0 or "". The resolver checks every action against the
/// song as it is when the musician applies it.
public struct SongAction: Codable, Equatable, Hashable, Sendable {
    public var kind: String
    public var part: Int
    public var fromBar: Int
    public var toBar: Int
    public var value: String
    public var amount: Double

    public init(kind: String, part: Int = 0, fromBar: Int = 0, toBar: Int = 0, value: String = "", amount: Double = 0) {
        self.kind = kind; self.part = part; self.fromBar = fromBar; self.toBar = toBar; self.value = value; self.amount = amount
    }

    public static let kinds = ["setEnergy", "setTexture", "setBass", "setRhythm", "setChords", "addTransition", "removeTransition", "repeatBars",
                               "addOutro", "setTempo", "setScale", "trackGain", "trackPan", "masterTweak", "setSpace", "setLimiter", "setStudioMix",
                               "setInstrument", "setKit", "setComplexity", "setIntensity", "setFills", "setVocalSpace", "setVocalChain", "setDrumTouch"]
    /// 59: the actions that choose a recorded instrument (whole tracks, any part).
    public static let instrumentKinds: Set<String> = ["setInstrument", "setKit"]
    /// 60: the session players of a part (part 0 = every part): complexity and intensity per role
    /// (value drums|bass|keys|all, amount 0…1), fills (value none|few|some|many, amount the fills'
    /// complexity 0…1) and room for the voice (value off|gentle|strong).
    public static let playerKinds: Set<String> = ["setComplexity", "setIntensity", "setFills", "setVocalSpace"]
    /// 58: `setStudioMix` (value dry|little|spacious turns the studio mix on with that room, off
    /// turns it off) is a mix change like the limiter. 60: `setVocalChain` (value a
    /// `VocalChainPreset`) processes the song's vocal audio track: mixing a voice in words.
    public static let mixKinds: Set<String> = ["trackGain", "trackPan", "masterTweak", "setSpace", "setLimiter", "setStudioMix", "setVocalChain"]
    /// The values `setStudioMix` takes.
    public static let studioMixValues = StudioRoom.allCases.map(\.rawValue) + ["off"]

    public static var schema: JSONValue {
        Schema.object([
            "kind": Schema.oneOf(kinds),
            "part": Schema.int("Part number from 1, or 0"),
            "fromBar": Schema.int("Song bar from 1, or 0"),
            "toBar": Schema.int("Song bar from 1, or 0"),
            "value": Schema.string("See SONG ACTIONS"),
            "amount": Schema.number("See SONG ACTIONS, or 0"),
        ])
    }

    public var isMix: Bool { Self.mixKinds.contains(kind) }
    /// 59: chooses a recorded instrument or kit.
    public var isInstrument: Bool { Self.instrumentKinds.contains(kind) }

    /// 59 · "setInstrument" names "<track id> <instrument id>": the last word is the instrument.
    public var instrumentValue: (track: String, instrument: String)? {
        let words = value.split(whereSeparator: \.isWhitespace).map(String.init)
        guard kind == "setInstrument", words.count >= 2, let last = words.last else { return nil }
        return (words.dropLast().joined(separator: " "), last)
    }

    /// 59 · The catalog instrument an instrument action ends up with in `project` (its id, or the
    /// repair the resolver applies within what the track can play); nil for other actions.
    public func instrumentEntry(in project: Project) -> InstrumentEntry? {
        if let named = instrumentValue {
            let role = SongActionResolver.track(named.track, in: project).map { project.tracks[$0].role }
            let kit = role == .drums || InstrumentCatalog.entry(named.instrument)?.isKit == true
            return InstrumentCatalog.repair(named.instrument, role: kit ? .drums : role)?.entry
        }
        return kind == "setKit" ? InstrumentCatalog.repair(value, role: .drums)?.entry : nil
    }

    /// A short line for previews (English; the app localizes the verbs).
    public func describe(in project: Project) -> String {
        let partName = project.sections.indices.contains(part - 1) ? project.sections[part - 1].name : ""
        switch kind {
        case "setEnergy": return String(format: NSLocalizedString("%@: %@", comment: "Action"), partName, NSLocalizedString((SectionEnergy(rawValue: value) ?? .normal).title, comment: "Energy"))
        case "setTexture": return String(format: NSLocalizedString("%@: texture %@", comment: "Action"), partName, NSLocalizedString((ChordTexture(rawValue: value) ?? .sustain).title, comment: "Texture"))
        case "setBass": return String(format: NSLocalizedString("%@: bass %@", comment: "Action"), partName, NSLocalizedString((BassStyle(rawValue: value) ?? .held).title, comment: "Bass style"))
        case "setRhythm": return String(format: NSLocalizedString("%@: beat %@", comment: "Action"), partName, NSLocalizedString(BeatPreset.preset(value)?.title ?? value, comment: "Beat"))
        case "setChords":
            // 65: a bar edit's chords name their bars, not a part.
            if partName.isEmpty, fromBar >= 1, toBar >= fromBar { return String(format: NSLocalizedString("Bars %d–%d: chords %@", comment: "Action"), fromBar, toBar, value) }
            return String(format: NSLocalizedString("%@: chords %@", comment: "Action"), partName, value)
        case "addTransition": return String(format: NSLocalizedString("End of %@: %@", comment: "Action"), partName, NSLocalizedString(SongActionResolver.transition(value)?.summary ?? value, comment: "Transition"))
        case "removeTransition": return String(format: NSLocalizedString("End of %@: straight on", comment: "Action"), partName)
        case "repeatBars": return String(format: NSLocalizedString("Repeat bars %d–%d ×%d", comment: "Action"), fromBar, toBar, Int(amount))
        case "addOutro": return NSLocalizedString("Add a calm outro", comment: "Action")
        case "setTempo": return String(format: NSLocalizedString("Tempo %d BPM", comment: "Action"), Int(amount))
        case "setScale": return String(format: NSLocalizedString("Scale: %@", comment: "Action"), NSLocalizedString(ScaleCatalog.kind(value)?.name ?? value, comment: "Scale"))
        case "trackGain": return String(format: NSLocalizedString("%@ %+.1f dB", comment: "Action"), NSLocalizedString(value.capitalized, comment: "Track role"), amount)
        case "trackPan": return String(format: NSLocalizedString("%@ pan %+.1f", comment: "Action"), NSLocalizedString(value.capitalized, comment: "Track role"), amount)
        case "masterTweak": return NSLocalizedString((MasterTweak(rawValue: value) ?? .louder).title, comment: "Master tweak")
        case "setSpace": return String(format: NSLocalizedString("Space: %@", comment: "Action"), value)
        case "setLimiter": return value == "off" ? NSLocalizedString("Limiter off", comment: "Action") : NSLocalizedString("Limiter on", comment: "Action")
        case "setStudioMix":
            guard let room = StudioRoom(rawValue: value) else { return NSLocalizedString("Studio mix off", comment: "Action") }
            return String(format: NSLocalizedString("Studio mix: %@", comment: "Action"), NSLocalizedString(room.title, comment: "Studio room"))
        case "setInstrument":
            // "Chords → String ensemble".
            guard let named = instrumentValue else { return value }
            let index = SongActionResolver.track(named.track, in: project)
            // 61: a melody track the action adds is shown by the name it gets ("Melody 1").
            let added = SongActionResolver.newMelody(named.track, in: project).map { String(format: NSLocalizedString("Melody %d", comment: "New track"), $0) }
            let track = index.map { project.tracks[$0].displayName } ?? added ?? named.track
            let role = index.map { project.tracks[$0].role }
            let title = InstrumentCatalog.repair(named.instrument, role: role)?.entry.localizedTitle ?? named.instrument
            return String(format: "%@ → %@", track, title)
        case "setKit":
            let title = InstrumentCatalog.repair(value, role: .drums)?.entry.localizedTitle ?? value
            return String(format: "%@ → %@", NSLocalizedString("Kit", comment: "Drum kit"), title)
        case "setComplexity", "setIntensity", "setFills", "setVocalSpace": return playersLine(partName)
        case "setVocalChain":
            // 60: "Voice processing: Radio" (the preset's name from the vocal table).
            let title = VocalChainPreset(rawValue: value).map { NSLocalizedString($0.title, tableName: "Vocal", comment: "Vocal preset") } ?? value
            return WholeSongStrings.t("Voice processing: %@", title)
        case "setDrumTouch":
            // 85: how the drums are played.
            switch value {
            case "ghosts" where amount <= 0: return NSLocalizedString("No ghost notes", comment: "Drum touch")
            case "ghosts": return String(format: NSLocalizedString("Ghost notes %d%%", comment: "Drum touch"), Int((amount * 100).rounded()))
            case "swing" where amount <= 0.5: return NSLocalizedString("Drums straight, no swing", comment: "Drum touch")
            case "swing": return String(format: NSLocalizedString("Swing %d%%", comment: "Drum touch"), Int((amount * 100).rounded()))
            case "snare" where amount.rounded() == 0: return NSLocalizedString("Snare on the grid", comment: "Drum touch")
            case "snare" where amount < 0: return String(format: NSLocalizedString("Snare %d ms ahead of the beat", comment: "Drum touch"), Int(-amount.rounded()))
            case "snare": return String(format: NSLocalizedString("Snare %d ms behind the beat", comment: "Drum touch"), Int(amount.rounded()))
            default: return kind
            }
        default: return kind
        }
    }

    /// 60 · "Players · Verse: Drums complexity 75%" for the edit review (`assistant.edit.players`).
    func playersLine(_ partName: String) -> String {
        let scope = part == 0 ? WholeSongStrings.t("every part") : partName
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        let percent = formatter.string(from: NSNumber(value: min(1, max(0, amount)))) ?? ""
        let detail: String
        switch kind {
        case "setComplexity": detail = WholeSongStrings.t("%@ complexity %@", Self.playerRole(value), percent)
        case "setIntensity": detail = WholeSongStrings.t("%@ intensity %@", Self.playerRole(value), percent)
        case "setFills": detail = Self.fills(value)
        default: detail = Self.vocalSpace(value)
        }
        return WholeSongStrings.t("Players · %@: %@", scope, detail)
    }

    static func playerRole(_ value: String) -> String {
        switch value {
        case "drums": WholeSongStrings.t("Drums")
        case "bass": WholeSongStrings.t("Bass")
        case "keys": WholeSongStrings.t("Keys")
        default: WholeSongStrings.t("Every player")
        }
    }

    static func fills(_ value: String) -> String {
        switch value {
        case "none": WholeSongStrings.t("no fills")
        case "few": WholeSongStrings.t("a few fills")
        case "some": WholeSongStrings.t("some fills")
        default: WholeSongStrings.t("many fills")
        }
    }

    static func vocalSpace(_ value: String) -> String {
        switch value {
        case "off": WholeSongStrings.t("no room for the voice")
        case "strong": WholeSongStrings.t("plenty of room for the voice")
        default: WholeSongStrings.t("some room for the voice")
        }
    }
}

public enum SongActionResolver {
    /// Named transitions the AI may ask for.
    public static func transition(_ value: String) -> SectionTransition? {
        switch value {
        case "fill-crash": SectionTransition(fill: .snare, beats: 2, crash: true)
        case "riser": SectionTransition(fill: .riser, beats: 4, crash: true)
        case "stop": SectionTransition(beats: 2, stop: .band)
        case "sweep-down": SectionTransition(beats: 4, sweep: .down)
        case "sweep-up": SectionTransition(beats: 4, sweep: .up)
        case "toms": SectionTransition(fill: .toms, beats: 1, crash: true)
        case "swell": SectionTransition(beats: 4, swell: true)
        case "pickup": SectionTransition(beats: 1, pickup: true)
        default: nil
        }
    }

    /// Applies actions in order; an action that doesn't fit the song is skipped and reported.
    @discardableResult
    public static func apply(_ actions: [SongAction], to project: inout Project) -> [String] {
        var repairs: [String] = []
        for action in actions {
            do { try apply(action, to: &project) }
            catch { repairs.append(String(format: NSLocalizedString("Skipped: %@", comment: "AI repair"), action.describe(in: project))) }
        }
        return repairs
    }

    static func section(_ action: SongAction, in project: Project) throws -> Section {
        guard project.sections.indices.contains(action.part - 1) else { throw MusicError.invalidProject }
        return project.sections[action.part - 1]
    }

    static func track(_ value: String, in project: Project) -> Int? {
        let word = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // "melody 2 (Flute)" → the id before the bracket; the name in it also matches.
        let id = word.split(separator: "(").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? word
        let named = { (name: String) in project.tracks.firstIndex { ($0.name ?? "").lowercased() == name } }
        switch id {
        case "chords", "harmony": return project.tracks.firstIndex { $0.role == .harmony }
        case "drums": return project.tracks.firstIndex { $0.role == .drums }
        case "bass":
            return project.tracks.firstIndex { $0.role == .bass } ?? BeatMachine.bassTrack(in: project)
                ?? project.tracks.firstIndex { track in track.role == .melody && ["bass", "бас"].contains { (track.name ?? "").lowercased().contains($0) } }
        case "melody": return project.tracks.firstIndex { $0.role == .melody }
        default:
            if id.hasPrefix("melody "), let number = Int(id.dropFirst(7)) {
                let melodies = project.tracks.indices.filter { project.tracks[$0].role == .melody }
                return melodies.indices.contains(number - 1) ? melodies[number - 1] : nil
            }
            if let inner = word.split(separator: "(").dropFirst().first.map({ $0.replacingOccurrences(of: ")", with: "").trimmingCharacters(in: .whitespaces) }),
               let index = named(inner) { return index }
            return named(id)
        }
    }

    /// 61 · The number of the melody track "melody N" adds when the song has N − 1 melody tracks
    /// and room for one more; nil for any other value.
    static func newMelody(_ value: String, in project: Project) -> Int? {
        let word = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let id = word.split(separator: "(").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? word
        guard id.hasPrefix("melody "), let number = Int(id.dropFirst(7)), project.tracks.count < 8 else { return nil }
        return number == project.tracks.filter({ $0.role == .melody }).count + 1 ? number : nil
    }

    /// 65 · `only` (song bars, 0-based, inclusive): a melody track the action adds plays only in these
    /// bars (a bar edit's selection); nil plays it over the whole song.
    public static func apply(_ action: SongAction, to project: inout Project, only: ClosedRange<Int>? = nil) throws {
        switch action.kind {
        case "setEnergy":
            let id = try section(action, in: project).id
            guard let energy = SectionEnergy(rawValue: action.value) else { throw MusicError.invalidProject }
            try BackingEditor.update([id], in: &project) { $0.energy = energy == .normal ? nil : energy }
        case "setTexture":
            let id = try section(action, in: project).id
            guard let texture = ChordTexture(rawValue: action.value) else { throw MusicError.invalidProject }
            try BackingEditor.update([id], in: &project) { $0.texture = texture == .sustain ? nil : texture }
        case "setBass":
            let id = try section(action, in: project).id
            guard let bass = BassStyle(rawValue: action.value) else { throw MusicError.invalidProject }
            try BackingEditor.update([id], in: &project) { $0.bass = bass }
        case "setRhythm":
            let id = try section(action, in: project).id
            guard let preset = BeatPreset.preset(action.value) else { throw MusicError.invalidProject }
            guard !BackingEditor.hasHandMadeDrums(project, sectionID: id) else { throw MusicError.invalidProject }
            try BackingEditor.placeRhythm(preset, at: .init(sectionID: id), in: &project)
        case "setChords":
            let target = try section(action, in: project)
            let slots = action.value.split(separator: ",").compactMap { item -> BackingEditor.ChordSlot? in
                let parts = item.split(separator: " ").map(String.init).filter { !$0.isEmpty }
                guard let symbol = parts.first, let chord = try? Chord.parse(symbol) else { return nil }
                let beats = parts.count > 1 ? Int(parts[1]) ?? 4 : 4
                return BackingEditor.ChordSlot(ScaleChords.nearest(chord, in: project), beats: min(64, max(1, beats)))
            }
            guard !slots.isEmpty else { throw BackingEditor.BackingError.noChords }
            try BackingEditor.writeChords(slots, sectionID: target.id, fill: true, in: &project)
        case "addTransition":
            let target = try section(action, in: project)
            guard let transition = transition(action.value), let index = project.sections.firstIndex(where: { $0.id == target.id }) else { throw MusicError.invalidProject }
            project.sections[index].transition = transition
        case "removeTransition":
            let target = try section(action, in: project)
            if let index = project.sections.firstIndex(where: { $0.id == target.id }) { project.sections[index].transition = nil }
        case "repeatBars":
            guard action.fromBar >= 1, action.toBar >= action.fromBar else { throw MusicError.invalidProject }
            try BackingEditor.repeatRange(startBar: action.fromBar - 1, bars: action.toBar - action.fromBar + 1, times: max(2, Int(action.amount)), in: &project)
        case "addOutro":
            try HintEngine.addOutro(NSLocalizedString("Outro", comment: "Section name"), in: &project)
        case "setTempo":
            guard (50...220).contains(action.amount) else { throw MusicError.invalidProject }
            project.bpm = action.amount.rounded()
        case "setScale":
            guard let kind = ScaleCatalog.kind(action.value) else { throw MusicError.invalidProject }
            try ScaleEditing.setScale(kind, in: &project)
        case "trackGain":
            guard let index = track(action.value, in: project) else { throw MusicError.invalidProject }
            project.tracks[index].gain = min(6, max(-60, project.tracks[index].gain + min(6, max(-6, action.amount))))
        case "trackPan":
            guard let index = track(action.value, in: project) else { throw MusicError.invalidProject }
            project.tracks[index].pan = min(1, max(-1, action.amount))
        case "masterTweak":
            guard let tweak = MasterTweak(rawValue: action.value) else { throw MusicError.invalidProject }
            tweak.apply(to: &project)
        case "setSpace":
            var fx = project.masterFX ?? MasterFX()
            switch action.value {
            case "none": fx.space = nil
            case "room": fx.space = .room
            case "hall": fx.space = .hall
            case "plate": fx.space = .plate
            case "spring": fx.space = .spring
            default: throw MusicError.invalidProject
            }
            project.masterFX = fx
        case "setLimiter":
            var fx = project.masterFX ?? MasterFX()
            fx.limiter = action.value != "off"
            project.masterFX = fx
        case "setStudioMix":
            // 58: a room turns the studio on (keeping its glue) and the limiter with it; "off"
            // turns it off and leaves the limiter.
            if action.value == "off" { project.setStudioMix(nil); break }
            guard let room = StudioRoom(rawValue: action.value) else { throw MusicError.invalidProject }
            project.setStudioMix(StudioMix(room: room, glue: project.studioMix?.glue ?? true))
        case "setInstrument":
            // 59: an instrument id from the catalog on a whole track; a kit named here goes to the
            // drum track. Claude only picks ids; an unknown one is repaired within what the track
            // can play (`instrumentRepairs` lists it) or the action is skipped.
            guard let named = action.instrumentValue else { throw MusicError.invalidProject }
            // 61: "melody N" for the next melody track adds it (a song without one asked for a flute).
            if track(named.track, in: project) == nil, newMelody(named.track, in: project) != nil,
               let found = InstrumentCatalog.repair(named.instrument, role: .melody), !found.entry.isKit {
                var grown = project
                try grown.addMelody()
                try grown.setInstrument(found.entry.id, track: grown.tracks.count - 1)
                // 63: the new track plays at once (an empty flute track was silent in the preview).
                // 84: a gong is struck and a tanpura hums, they get no tune.
                if !NamedTextures.play(grown.tracks.count - 1, only: only, in: &grown) { MelodyWriting.fillSilent(grown.tracks.count - 1, only: only, in: &grown) }
                project = grown
                break
            }
            guard let index = track(named.track, in: project) else { throw MusicError.invalidProject }
            let role = project.tracks[index].role
            if role == .drums || InstrumentCatalog.entry(named.instrument)?.isKit == true {
                guard let kit = InstrumentCatalog.repair(named.instrument, role: .drums) else { throw MusicError.invalidProject }
                try project.setKit(kit.entry.id)
            } else {
                guard let found = InstrumentCatalog.repair(named.instrument, role: role) else { throw MusicError.invalidProject }
                try project.setInstrument(found.entry.id, track: index)
            }
        case "setKit":
            guard let kit = InstrumentCatalog.repair(action.value, role: .drums) else { throw MusicError.invalidProject }
            try project.setKit(kit.entry.id)
        case "setComplexity", "setIntensity", "setFills", "setVocalSpace":
            try applyPlayers(action, to: &project)
        case "setVocalChain":
            // 60: the vocal audio track (else the first audio track) takes the preset's chain and sends.
            guard let preset = VocalChainPreset(rawValue: action.value), let index = vocalTrack(in: project) else { throw MusicError.invalidProject }
            project.audioTracks?[index].inserts = preset.chain
            project.audioTracks?[index].sends = preset.sends
            AudioTrackEditing.normalize(&project)
        case "setDrumTouch":
            // 85: ghosts 0…1, swing 0.5…0.75, the snare −30…30 ms. The strokes in the patterns stay as they are.
            guard action.amount.isFinite else { throw MusicError.invalidProject }
            var touch = project.drumTouch ?? DrumTouch()
            func fitted(_ range: ClosedRange<Double>) -> Double { min(range.upperBound, max(range.lowerBound, action.amount)) }
            switch action.value {
            case "ghosts": touch.ghosts = fitted(DrumTouch.ghostRange)
            case "swing": touch.swing = fitted(DrumTouch.swingRange)
            case "snare": touch.snareOffset = action.amount.rounded() == 0 ? nil : fitted(DrumTouch.snareOffsetRange)
            default: throw MusicError.invalidProject
            }
            project.drumTouch = touch.stored
        default:
            throw MusicError.invalidProject
        }
        try project.validate()
    }

    /// 60 · The audio track a vocal mix change goes to: the first vocal track, else the first audio track.
    public static func vocalTrack(in project: Project) -> Int? {
        let tracks = project.audioTracks ?? []
        return tracks.firstIndex { $0.kind == .vocal } ?? tracks.indices.first
    }

    /// 60 · Session players of one part (part 0 = every part): turns them on where they were classic.
    static func applyPlayers(_ action: SongAction, to project: inout Project) throws {
        let ids = action.part == 0 ? project.sections.map(\.id) : [try section(action, in: project).id]
        let amount = min(1, max(0, action.amount))
        let change: (inout SessionPlayers) -> Void
        switch action.kind {
        case "setComplexity", "setIntensity":
            let complexity = action.kind == "setComplexity"
            let roles = action.value == "all" ? ["drums", "bass", "keys"] : [action.value]
            guard roles.allSatisfy({ ["drums", "bass", "keys"].contains($0) }) else { throw MusicError.invalidProject }
            change = { players in
                for role in roles {
                    var axes = (role == "drums" ? players.drums : role == "bass" ? players.bass : players.keys) ?? PlayerAxes()
                    if complexity { axes.complexity = amount } else { axes.intensity = amount }
                    if role == "drums" { players.drums = axes } else if role == "bass" { players.bass = axes } else { players.keys = axes }
                }
            }
        case "setFills":
            guard let fills = FillAmount(rawValue: action.value) else { throw MusicError.invalidProject }
            change = { players in players.fills = FillSettings(amount: fills, complexity: action.amount > 0 ? amount : nil) }
        default:
            guard let space = VocalSpace(rawValue: action.value) else { throw MusicError.invalidProject }
            change = { players in players.vocalSpace = space }
        }
        try BackingEditor.update(ids, in: &project) { backing in
            var players = backing.players ?? SessionPlayers()
            change(&players)
            backing.players = players
        }
    }

    /// 59 · The repair lines for instrument actions whose id the catalog does not have ("Claude
    /// suggested “celesta”; there isn’t one, so it used Glockenspiel."), for the preview.
    public static func instrumentRepairs(_ actions: [SongAction], in project: Project) -> [String] {
        actions.compactMap { action -> String? in
            let asked: String, role: TrackRole?
            if let named = action.instrumentValue {
                asked = named.instrument
                role = track(named.track, in: project).map { project.tracks[$0].role }
            } else if action.kind == "setKit" {
                asked = action.value; role = .drums
            } else { return nil }
            let kit = role == .drums || InstrumentCatalog.entry(asked)?.isKit == true
            guard let found = InstrumentCatalog.repair(asked, role: kit ? .drums : role), found.repaired else { return nil }
            return String(format: NSLocalizedString("Claude suggested “%@”; there isn’t one, so it used %@.", comment: "AI repair"), asked, found.entry.localizedTitle)
        }
    }
}
