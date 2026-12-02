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
    /// overlaps a new note by ≥ 60 %.
    public var analysisVersion: Int
    public var notes: [SungNote]
    public var edits: [PitchEdit]?
    /// Take-wide correction amount, 0…1 (nil = 1).
    public var amount: Double?
    /// What edited centres snap to (nil = the song's scale).
    public var scale: TuneScale?
    public init(assetID: UUID, analysisVersion: Int, notes: [SungNote], edits: [PitchEdit]? = nil, amount: Double? = nil, scale: TuneScale? = nil) {
        self.assetID = assetID; self.analysisVersion = analysisVersion; self.notes = notes; self.edits = edits; self.amount = amount; self.scale = scale
    }

    public static let maximumNotes = 8_192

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
    }
}
