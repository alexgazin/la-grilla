import AudioDSP
import Foundation

// MARK: - 60 · Vocoder and talkbox on an audio track (group G domain and UI, architect A11.8, design §21.5)
//
// An insert on the 60 strip, after the tune slot: the voice shapes a carrier played from the song's chords through
// our own synths (group K implements `lg_audio_vocoder`). Nil on a track = off and bit-identical; any value makes
// the song schema 17 (`AudioTrack.usesAudio2`).

public enum VocoderKind: String, Codable, CaseIterable, Sendable {
    case vocoder, talkbox
    /// `LGVocoder.mode`.
    public var mode: Int32 { self == .vocoder ? 0 : 1 }
    public var titleKey: String { self == .vocoder ? "Vocoder" : "Talkbox" }
}

/// What plays the carrier.
public enum VocoderCarrier: String, Codable, CaseIterable, Sendable {
    /// The chord track's notes (the default): "Carrier: the song's chords".
    case chords
    /// The melody track's notes.
    case melody
    /// One held note ("robot").
    case fixedNote
    public var titleKey: String {
        switch self { case .chords: "the song's chords"; case .melody: "the melody"; case .fixedNote: "one note" }
    }
}

/// The carrier's sound (`LGVocoder.wave`): our synth shapes, never heard alone.
public enum VocoderSound: String, Codable, CaseIterable, Sendable {
    case warmPad, saw, pulse, supersaw
    public var wave: Int32 { switch self { case .saw: 0; case .pulse: 1; case .supersaw: 2; case .warmPad: 3 } }
    public var titleKey: String { switch self { case .warmPad: "Warm pad"; case .saw: "Saw"; case .pulse: "Pulse"; case .supersaw: "Supersaw" } }
}

public struct VocoderSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var kind: VocoderKind
    public var carrier: VocoderCarrier
    public var sound: VocoderSound
    /// Wet share 0…1 ("Mix").
    public var mix: Double
    /// 0…1 ("Brightness").
    public var brightness: Double
    /// Carrier glide in seconds, 0…0.5 ("Glide").
    public var glide: Double
    /// Channel vocoder bands, 8…32; nil = 16.
    public var bands: Int?
    /// −12…12 semitones; nil = 0.
    public var formant: Double?
    /// The fixed note's MIDI pitch (carrier `.fixedNote`); nil = the song's key note in octave 3.
    public var fixedPitch: Int?

    public init(enabled: Bool = true, kind: VocoderKind = .vocoder, carrier: VocoderCarrier = .chords, sound: VocoderSound = .warmPad,
                mix: Double = 1, brightness: Double = 0.5, glide: Double = 0.03, bands: Int? = nil, formant: Double? = nil, fixedPitch: Int? = nil) {
        self.enabled = enabled; self.kind = kind; self.carrier = carrier; self.sound = sound; self.mix = mix; self.brightness = brightness
        self.glide = glide; self.bands = bands; self.formant = formant; self.fixedPitch = fixedPitch
    }

    public func validate() throws {
        for value in [mix, brightness] { guard value.isFinite, (0...1).contains(value) else { throw MusicError.invalidProject } }
        guard glide.isFinite, (0...0.5).contains(glide) else { throw MusicError.invalidProject }
        if let bands { guard (8...32).contains(bands) else { throw MusicError.invalidProject } }
        if let formant { guard formant.isFinite, (-12...12).contains(formant) else { throw MusicError.invalidProject } }
        if let fixedPitch { guard (24...96).contains(fixedPitch) else { throw MusicError.invalidProject } }
    }

    /// Presets (Voloco-style, A11.8): Robot, Daft, Talkbox, Vocoder choir. The inspector's two tiles use
    /// `.vocoderChoir` (`fx.preset.vocoder`) and `.talkbox` (`fx.preset.talkbox`).
    public enum Preset: String, CaseIterable, Sendable { case robot, daft, talkbox, vocoderChoir }

    public static func preset(_ preset: Preset) -> VocoderSettings {
        switch preset {
        case .robot: VocoderSettings(kind: .vocoder, carrier: .fixedNote, sound: .saw, mix: 1, brightness: 0.6, glide: 0, bands: 16)
        case .daft: VocoderSettings(kind: .talkbox, carrier: .melody, sound: .supersaw, mix: 1, brightness: 0.7, glide: 0.06)
        case .talkbox: VocoderSettings(kind: .talkbox, carrier: .chords, sound: .saw, mix: 1, brightness: 0.55, glide: 0.04)
        case .vocoderChoir: VocoderSettings(kind: .vocoder, carrier: .chords, sound: .warmPad, mix: 0.85, brightness: 0.5, glide: 0.03, bands: 24)
        }
    }

    /// The kernel insert for this track (`lg_audio_vocoder`). `sourceTrack` is the index of the MIDI track whose
    /// notes play the carrier; `keyRoot` sets the fixed note when none is chosen.
    public func kernel(sourceTrack: Int, keyRoot: Int) -> LGVocoder {
        var v = LGVocoder()
        v.enabled = enabled ? 1 : 0
        v.mode = kind.mode
        v.bands = Int32(bands ?? 16)
        // The kernel's carriers (GrillaKernel.h): 1 = the chord tones (lg_tune_chords), which live and
        // export play alike even when the chord track is muted; 0 = a track's sounding notes (the melody);
        // 2 = one fixed note.
        switch carrier {
        case .chords: v.carrier = 1
        case .melody: v.carrier = 0
        case .fixedNote: v.carrier = 2
        }
        v.sourceTrack = Int32(max(0, min(7, sourceTrack)))
        v.fixedPitch = Int32(fixedPitch ?? (48 + ((keyRoot % 12) + 12) % 12))
        v.wave = sound.wave
        v.formantShift = Float(formant ?? 0)
        v.sibilance = 0.5
        v.mix = Float(mix)
        v.attackMs = 5
        v.releaseMs = 40
        // Brightness 0…1 (0.5 = as is) is the kernel's tilt −1…1; glide in seconds.
        v.brightness = Float(max(-1, min(1, (brightness - 0.5) * 2)))
        v.glideMs = Float(max(0, min(1000, glide * 1000)))
        return v
    }
}

public extension Project {
    /// The MIDI track that plays a vocoder's carrier, or nil when the song has none (the carrier then holds
    /// the key note: "No chords in these bars, so the carrier holds D").
    func vocoderSourceTrack(_ carrier: VocoderCarrier) -> Int? {
        switch carrier {
        case .chords: tracks.firstIndex { $0.role == .harmony }
        case .melody: tracks.firstIndex { $0.role == .melody }
        case .fixedNote: nil
        }
    }

    /// True when the bars of a range have no chord to play the carrier (design `fx.vocoder.no-chords`).
    func vocoderHasNoChords() -> Bool {
        guard let index = vocoderSourceTrack(.chords) else { return true }
        let patternIDs = Set(tracks[index].clips.map(\.patternID))
        return !patterns.contains { patternIDs.contains($0.id) && !$0.chords.isEmpty }
    }
}
