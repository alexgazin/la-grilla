import Foundation

// MARK: - 60 · Sung notes of vocal takes and their pitch edits (architect A2.3, A2.4; group H)
//
// Every vocal take is analysed after recording (pYIN through `lg_voice_push`, up to 600 s). Its notes
// live in the project (`Project.voiceTakes`, schema 17); frames and onsets for drawing are a cache in
// `Library/Caches/VoiceTakes/<sha>.lgvf`. Edits are a list over the recording, which itself never
// changes: the graph renders a cached take (`lg_tune_render`) keyed by the dry take and the edits.

/// A sung note in take time (seconds), pitch in fractional MIDI (`lg_voice_notes`).
public struct SungNote: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var onset: Double
    public var duration: Double
    public var pitch: Double
    public var confidence: Double
    /// The syllable under the note (51's hyphen convention, "_" for a melisma; `LyricAligner`).
    public var syllable: String?
    public init(id: UUID = UUID(), onset: Double, duration: Double, pitch: Double, confidence: Double, syllable: String? = nil) {
        self.id = id; self.onset = onset; self.duration = duration; self.pitch = pitch; self.confidence = confidence; self.syllable = syllable
    }
}

/// One note's edit on the pitch graph; nil fields keep the note as sung.
public struct PitchEdit: Codable, Equatable, Sendable {
    public var note: UUID
    /// New centre (fractional MIDI).
    public var center: Double?
    /// 0…1: how much of the drift under 2 Hz is removed.
    public var flatten: Double?
    /// 0…2: vibrato depth kept (1 = as sung).
    public var vibratoScale: Double?
    /// Seconds the note's start and end move (±1).
    public var startShift: Double?
    public var endShift: Double?
    /// −12…12.
    public var formantSemitones: Double?
    public init(note: UUID, center: Double? = nil, flatten: Double? = nil, vibratoScale: Double? = nil, startShift: Double? = nil,
                endShift: Double? = nil, formantSemitones: Double? = nil) {
        self.note = note; self.center = center; self.flatten = flatten; self.vibratoScale = vibratoScale
        self.startShift = startShift; self.endShift = endShift; self.formantSemitones = formantSemitones
    }
}

public struct VoiceTakeData: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID { assetID }
    public var assetID: UUID
    /// The analyser version that found the notes; a newer one re-analyses and keeps edits whose note
    /// overlaps a new note by ≥ 60 % (`reanalyzed(with:version:)`).
    public var analysisVersion: Int
    public var notes: [SungNote]
    public var edits: [PitchEdit]?
    /// "Snap to scale" (design §2.3), 0…1: how far every confident note is pulled to its nearest
    /// scale note. Nil = no take-wide snap (as sung); a note dragged on the graph is always exact.
    public var amount: Double?
    /// What centres snap to: nil or `.song` = the song's scale (or `snapScale`), `.chordTones` = the
    /// chord track's tones where there is a chord, `.chromatic` = any semitone.
    public var scale: TuneScale?
    /// 60 · Pull time in ms, 0 robot … 400 natural (design §2.3 "Speed"); nil = 80.
    public var speedMs: Double?
    /// 60 · "Leave vibrato alone" (design §2.3); nil = on. Off flattens the vibrato of every note
    /// whose edit does not say otherwise.
    public var keepVibrato: Bool?
    /// 60 · A plain scale or a handpan layout on a tonic (design §2.4); nil = as in the song.
    public var snapScale: VocalSnapScale?
    public init(assetID: UUID, analysisVersion: Int, notes: [SungNote], edits: [PitchEdit]? = nil, amount: Double? = nil, scale: TuneScale? = nil,
                speedMs: Double? = nil, keepVibrato: Bool? = nil, snapScale: VocalSnapScale? = nil) {
        self.assetID = assetID; self.analysisVersion = analysisVersion; self.notes = notes; self.edits = edits; self.amount = amount; self.scale = scale
        self.speedMs = speedMs; self.keepVibrato = keepVibrato; self.snapScale = snapScale
    }

    public static let maximumNotes = 8_192
    /// The pull time when a take has none (design §2.3: "80 ms").
    public static let defaultSpeedMs = 80.0
    public static let maximumSpeedMs = 400.0

    public func validate(assets: [UUID: AudioAssetRecord]) throws {
        guard let record = assets[assetID], analysisVersion >= 1, notes.count <= Self.maximumNotes, Set(notes.map(\.id)).count == notes.count else { throw MusicError.invalidProject }
        for note in notes {
            guard note.onset.isFinite, note.onset >= 0, note.duration.isFinite, note.duration > 0, note.onset + note.duration <= record.duration + 0.01,
                  note.pitch.isFinite, (0...127).contains(note.pitch), note.confidence.isFinite, (0...1).contains(note.confidence),
                  (note.syllable?.count ?? 0) <= 32 else { throw MusicError.invalidProject }
        }
        let ids = Set(notes.map(\.id))
        let edits = edits ?? []
        guard edits.count <= notes.count, Set(edits.map(\.note)).count == edits.count else { throw MusicError.invalidProject }
        for edit in edits {
            guard ids.contains(edit.note) else { throw MusicError.invalidProject }
            if let center = edit.center { guard center.isFinite, (0...127).contains(center) else { throw MusicError.invalidProject } }
            if let flatten = edit.flatten { guard flatten.isFinite, (0...1).contains(flatten) else { throw MusicError.invalidProject } }
            if let scale = edit.vibratoScale { guard scale.isFinite, (0...2).contains(scale) else { throw MusicError.invalidProject } }
            for shift in [edit.startShift, edit.endShift].compactMap({ $0 }) { guard shift.isFinite, (-1...1).contains(shift) else { throw MusicError.invalidProject } }
            if let formant = edit.formantSemitones { guard formant.isFinite, (-12...12).contains(formant) else { throw MusicError.invalidProject } }
        }
        if let amount { guard amount.isFinite, (0...1).contains(amount) else { throw MusicError.invalidProject } }
        if let speedMs { guard speedMs.isFinite, (0...Self.maximumSpeedMs).contains(speedMs) else { throw MusicError.invalidProject } }
        try snapScale?.validate()
    }

    /// The edit of `note`, if any.
    public func edit(for note: UUID) -> PitchEdit? { edits?.first { $0.note == note } }
    /// Replaces the edit of `edit.note` (an empty edit removes it; no edits left = nil), in note order.
    public mutating func setEdit(_ edit: PitchEdit) {
        var list = (edits ?? []).filter { $0.note != edit.note }
        if !edit.isEmpty { list.append(edit) }
        let order = Dictionary(notes.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        list.sort { (order[$0.note] ?? 0) < (order[$1.note] ?? 0) }
        edits = list.isEmpty ? nil : list
    }
    /// True when nothing on the take changes how it sounds (it plays the dry recording).
    public var playsAsSung: Bool { (edits ?? []).isEmpty && (amount ?? 0) == 0 && keepVibrato != false }

    /// "Split" (design §2.2 ⋯ menu): the note becomes two at its middle; both halves keep its edit
    /// and the second one has no syllable. False for a note too short to split (under 120 ms).
    @discardableResult public mutating func split(_ id: UUID) -> Bool {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].duration >= 0.12, notes.count < Self.maximumNotes else { return false }
        var first = notes[index], second = notes[index]
        first.duration = notes[index].duration / 2
        second.id = StableID.uuid("split|" + id.uuidString + "|\(notes.count)")
        second.onset = first.end; second.duration = notes[index].duration - first.duration; second.syllable = nil
        notes[index] = first
        notes.insert(second, at: index + 1)
        if var edit = edit(for: id) { edit.note = second.id; edit.startShift = nil; setEdit(edit) }
        return true
    }
    /// "Join with next": the note runs on to the end of the next one, which goes (with its edit).
    @discardableResult public mutating func join(_ id: UUID) -> Bool {
        guard let index = notes.firstIndex(where: { $0.id == id }), index + 1 < notes.count else { return false }
        let next = notes[index + 1]
        notes[index].duration = max(notes[index].duration, next.end - notes[index].onset)
        if notes[index].syllable == nil { notes[index].syllable = next.syllable }
        notes.remove(at: index + 1)
        edits = edits?.filter { $0.note != next.id }
        if edits?.isEmpty == true { edits = nil }
        return true
    }

    /// After a new analysis (a newer analyser), keeps each edit and syllable whose note overlaps a new
    /// note by at least 60 % of the old note's length, mapped to the new note's id. Edits that find no
    /// note are returned, never dropped silently (architect A2.4).
    public func reanalyzed(with fresh: [SungNote], version: Int) -> (take: VoiceTakeData, unmatched: [PitchEdit]) {
        var result = self
        result.analysisVersion = version
        var notes = fresh
        func match(_ old: SungNote) -> Int? {
            var best: (index: Int, overlap: Double)?
            for (index, candidate) in notes.enumerated() {
                let overlap = min(old.end, candidate.end) - max(old.onset, candidate.onset)
                guard overlap >= 0.6 * old.duration, overlap > (best?.overlap ?? -1) else { continue }
                best = (index, overlap)
            }
            return best?.index
        }
        var mapped: [PitchEdit] = [], unmatched: [PitchEdit] = []
        for old in self.notes {
            let index = match(old)
            if let index, let syllable = old.syllable, notes[index].syllable == nil { notes[index].syllable = syllable }
            guard let edit = edit(for: old.id) else { continue }
            if let index, !mapped.contains(where: { $0.note == notes[index].id }) {
                var moved = edit
                moved.note = notes[index].id
                mapped.append(moved)
            } else {
                unmatched.append(edit)
            }
        }
        result.notes = notes
        result.edits = nil
        for edit in mapped { result.setEdit(edit) }
        return (result, unmatched)
    }
}

public extension PitchEdit {
    /// True when the edit changes nothing (the note plays as sung).
    var isEmpty: Bool { center == nil && flatten == nil && vibratoScale == nil && startShift == nil && endShift == nil && formantSemitones == nil }
}

public extension SungNote {
    /// Notes the analyser was not sure of (quiet, noisy) are not snapped until touched (design §2.2).
    static let unsureConfidence = 0.5
    var isUnsure: Bool { confidence < Self.unsureConfidence }
    var end: Double { onset + duration }
}

/// 60 · The scale a take snaps to on the pitch graph when it is not the song's (design §2.4): a
/// plain scale or one of the nine handpan layouts of `ScaleCatalog`, on a tonic.
public struct VocalSnapScale: Codable, Equatable, Hashable, Sendable {
    /// A `ScaleCatalog` id: "major", "minor", "major-pentatonic", "minor-pentatonic" or a handpan id.
    public var kind: String
    /// The tonic's pitch class (0 = C).
    public var root: Int
    public init(kind: String, root: Int) { self.kind = kind; self.root = ((root % 12) + 12) % 12 }
    public var catalog: ScaleKind? { ScaleCatalog.kind(kind) }
    public var isHandpan: Bool { catalog?.isHandpan ?? false }
    public var pitchClasses: Set<Int> { Set((catalog?.intervals ?? [0, 2, 4, 5, 7, 9, 11]).map { ($0 + root) % 12 }) }
    public func validate() throws {
        guard catalog != nil, (0...11).contains(root) else { throw MusicError.invalidProject }
    }
}

public extension Project {
    /// The analysis of a recording, if it has one.
    func voiceTake(_ assetID: UUID) -> VoiceTakeData? { voiceTakes?.first { $0.assetID == assetID } }
    /// Replaces (or adds) a take's analysis; nil removes it, and no takes left = nil (no 60 key).
    mutating func setVoiceTake(_ take: VoiceTakeData?, for assetID: UUID) {
        var list = (voiceTakes ?? []).filter { $0.assetID != assetID }
        if let take { list.append(take) }
        voiceTakes = list.isEmpty ? nil : list
    }
}
