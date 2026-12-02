import Foundation

// MARK: - 60 · "Whole song in one tap" (architect A5; group C)
//
// Three heavy Claude calls (song plan, guide melodies, lyrics draft) plus rules for sound, mix and
// master, through the existing relay; an offline rules version is free. Everything lands as one undo
// and "Sing" opens the vocal studio (`Session.openVocalStudio(arm:)`). Claude never receives audio,
// takes or sung notes. Step 0: the plan schemas (static, no per-request enums, as `ClaudeTask`
// requires) and the pipeline's steps; group C writes the tasks, the fitting and the state machine.

/// The plan Claude writes first: form with roles, chords, rhythm, bass, texture, energy, feel,
/// players, instruments (catalog ids), vocal range and guide sound.
public struct WholeSongPlan: Codable, Equatable, Sendable {
    /// complexity 0…4, intensity 0…4, fills none|few|some|many, vocalSpace off|gentle|strong.
    public struct Players: Codable, Equatable, Sendable {
        public var complexity: Int
        public var intensity: Int
        public var fills: String
        public var vocalSpace: String
    }
    public struct Part: Codable, Equatable, Sendable {
        public var name: String
        /// intro|verse|prechorus|chorus|bridge|solo|outro
        public var role: String
        public var bars: Int
        public var chords: [BackingPlan.ChordStep]
        public var rhythm: String
        public var bass: String
        public var texture: String
        public var energy: String
        public var feel: String?
        public var strumHand: String?
        public var players: Players?
        public var sings: Bool
    }
    /// Range like "A3", "E5"; guide choir|lead|piano.
    public struct Vocal: Codable, Equatable, Sendable {
        public var low: String
        public var high: String
        public var guide: String
    }
    public var title: String
    public var tempo: Int
    public var key: BackingPlan.Key
    /// "" or a `ScaleCatalog` id.
    public var scale: String
    public var parts: [Part]
    public var instruments: BackingPlan.Instruments?
    public var vocal: Vocal
    public var explanation: String
}

/// One guide line for the first part of each singing role (≤ 4 roles, ≤ 32 bars), in the 57 note-line
/// grammar; the app copies it to the repeats.
public struct GuideMelodyPlan: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        /// Part index from 1.
        public var part: Int
        /// Song bars.
        public var bars: [MelodyBarLine]
    }
    public var lines: [Line]
    public var explanation: String
}

/// Lines per singing part with syllable targets from the guide's phrases; the chorus is written once.
/// Only a draft (manager decision D4): the musician's own words go to Claude only when they ask.
public struct LyricsDraftPlan: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        public var text: String
        public var syllables: Int
    }
    public struct Part: Codable, Equatable, Sendable {
        public var part: Int
        public var lines: [Line]
    }
    public var title: String
    public var parts: [Part]
    public var explanation: String
}

/// The pipeline: idle → plan → melody → lyrics → sound → guide → ready, or failed at a step.
public enum WholeSongStep: String, Codable, CaseIterable, Sendable {
    case plan, melody, lyrics, sound, guide
    /// The steps that call Claude (the others are rules on this iPhone).
    public var usesClaude: Bool { self == .plan || self == .melody || self == .lyrics }
}

public enum WholeSongState: Equatable, Sendable {
    case idle
    case working(WholeSongStep)
    case ready
    case failed(WholeSongStep, retryable: Bool)
    case stopped
}
