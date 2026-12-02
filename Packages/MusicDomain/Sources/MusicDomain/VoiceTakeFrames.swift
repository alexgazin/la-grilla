import AudioDSP
import Foundation

// MARK: - 60 · Analysis of a vocal take (architect A2.3; group H)
//
// After a take is recorded (and on open for takes without data) the app streams it through the 59
// pYIN analyser (`lg_voice_*`, melody mode, up to 600 s). The notes go into the project
// (`Project.voiceTakes`); the 100 fps frames and the onsets with their features are a cache
// (`Library/Caches/VoiceTakes/<sha>.lgvf`) for the pitch graph, the target curve and the lyric
// aligner. Everything here is deterministic: the same samples give the same notes and ids.

/// One onset of a take with the features the lyric aligner reads (`LGVoiceOnset`).
public struct VoiceTakeOnset: Equatable, Sendable {
    public var time: Float, strength: Float, peakDB: Float, lowRatio: Float, centroid: Float, flatness: Float, highRatio: Float, zcr: Float, decay: Float
    public init(time: Float, strength: Float, peakDB: Float = -60, lowRatio: Float = 0, centroid: Float = 0, flatness: Float = 0, highRatio: Float = 0,
                zcr: Float = 0, decay: Float = 0) {
        self.time = time; self.strength = strength; self.peakDB = peakDB; self.lowRatio = lowRatio; self.centroid = centroid
        self.flatness = flatness; self.highRatio = highRatio; self.zcr = zcr; self.decay = decay
    }
    static let fieldCount = 9
    var fields: [Float] { [time, strength, peakDB, lowRatio, centroid, flatness, highRatio, zcr, decay] }
    init(fields: ArraySlice<Float>) {
        let f = Array(fields)
        self.init(time: f[0], strength: f[1], peakDB: f[2], lowRatio: f[3], centroid: f[4], flatness: f[5], highRatio: f[6], zcr: f[7], decay: f[8])
    }
}

/// The 100 fps analysis frames of a take (frame k at k × 10 ms) and its onsets.
public struct VoiceTakeFrames: Equatable, Sendable {
    public static let framesPerSecond = 100.0
    /// Hz, 0 = unvoiced.
    public var f0: [Float]
    /// pYIN voiced probability, 0…1.
    public var voiced: [Float]
    /// Linear RMS (full-scale sine = 0.707).
    public var rms: [Float]
    public var highRatio: [Float]
    public var flatness: [Float]
    public var onsets: [VoiceTakeOnset]
    public init(f0: [Float], voiced: [Float], rms: [Float], highRatio: [Float]? = nil, flatness: [Float]? = nil, onsets: [VoiceTakeOnset] = []) {
        self.f0 = f0; self.voiced = voiced; self.rms = rms
        self.highRatio = highRatio ?? [Float](repeating: 0, count: f0.count)
        self.flatness = flatness ?? [Float](repeating: 0, count: f0.count)
        self.onsets = onsets
    }
    public var count: Int { f0.count }
    public var seconds: Double { Double(count) / Self.framesPerSecond }
    public static func frame(_ seconds: Double) -> Int { Int((seconds * framesPerSecond).rounded()) }
    /// Fractional MIDI of frame `k`, nil when unvoiced.
    public func midi(_ k: Int) -> Double? {
        guard f0.indices.contains(k), f0[k] > 0 else { return nil }
        return 69 + 12 * log2(Double(f0[k]) / 440)
    }
    public func decibels(_ k: Int) -> Double { rms.indices.contains(k) ? 20 * log10(max(1e-7, Double(rms[k]))) : -140 }

    // MARK: Cache file: "LGVF", version, frame count, onset count, then Float32 little-endian arrays.

    public static let fileVersion: UInt32 = 1
    public func encoded() -> Data {
        var data = Data("LGVF".utf8)
        func u32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func floats(_ values: [Float]) { for value in values { u32(value.bitPattern) } }
        u32(Self.fileVersion); u32(UInt32(count)); u32(UInt32(onsets.count))
        for array in [f0, voiced, rms, highRatio, flatness] { floats(array) }
        floats(onsets.flatMap(\.fields))
        return data
    }
    public static func decode(_ data: Data) throws -> VoiceTakeFrames {
        let bytes = [UInt8](data)
        guard bytes.count >= 16, Array(bytes[0..<4]) == Array("LGVF".utf8) else { throw ExportError.invalidArchive }
        func u32(_ at: Int) -> UInt32 { UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24 }
        let version = u32(4), frames = Int(u32(8)), onsetCount = Int(u32(12))
        let maximumFrames = Int(Double(LG_VOICE_MAX_SECONDS) * framesPerSecond) + 2
        guard version == fileVersion, frames <= maximumFrames, onsetCount <= maximumFrames,
              bytes.count == 16 + 4 * (5 * frames + VoiceTakeOnset.fieldCount * onsetCount) else { throw ExportError.invalidArchive }
        var cursor = 16
        func floats(_ n: Int) -> [Float] {
            var result = [Float](); result.reserveCapacity(n)
            for _ in 0..<n { let value = Float(bitPattern: u32(cursor)); result.append(value.isFinite ? value : 0); cursor += 4 }
            return result
        }
        let f0 = floats(frames), voiced = floats(frames), rms = floats(frames), high = floats(frames), flat = floats(frames)
        let raw = floats(VoiceTakeOnset.fieldCount * onsetCount)
        let onsets = (0..<onsetCount).map { VoiceTakeOnset(fields: raw[($0 * VoiceTakeOnset.fieldCount)..<(($0 + 1) * VoiceTakeOnset.fieldCount)]) }
        return VoiceTakeFrames(f0: f0, voiced: voiced, rms: rms, highRatio: high, flatness: flat, onsets: onsets)
    }
}

/// What the vocal studio says about a take (design §2.6).
public struct VoiceTakeQuality: Equatable, Sendable {
    /// Notes not snapped until touched (`vocal.notice.noisy`).
    public var unsureNotes: Int
    /// Chords or an instrument, not one voice (`vocal.notice.polyphonic`).
    public var polyphonic: Bool
    /// No notes at all (`vocal.empty`).
    public var silent: Bool
    public init(unsureNotes: Int, polyphonic: Bool, silent: Bool) { self.unsureNotes = unsureNotes; self.polyphonic = polyphonic; self.silent = silent }
    /// Many unsure notes: the "Noisy" notice shows (more than a fifth of the notes, at least three).
    public func noisy(of total: Int) -> Bool { unsureNotes >= 3 && Double(unsureNotes) > 0.2 * Double(max(1, total)) }
}

/// Deterministic ids for analysed notes: the same take always gives the same note ids, so edits
/// and syllables stay attached when the same analyser runs again.
public enum StableID {
    public static func uuid(_ text: String) -> UUID {
        var hex = [CChar](repeating: 0, count: 65)
        let bytes = Array(text.utf8)
        _ = bytes.withUnsafeBufferPointer { lg_sha256($0.baseAddress, Int32($0.count), &hex) }
        let digits = hex.prefix(32).map { UInt8(bitPattern: $0) }
        var raw = [UInt8](repeating: 0, count: 16)
        for index in 0..<16 {
            func nibble(_ c: UInt8) -> UInt8 { c >= 97 ? c - 87 : c - 48 }
            raw[index] = nibble(digits[2 * index]) << 4 | nibble(digits[2 * index + 1])
        }
        raw[6] = (raw[6] & 0x0F) | 0x50   // name-based
        raw[8] = (raw[8] & 0x3F) | 0x80
        return UUID(uuid: (raw[0], raw[1], raw[2], raw[3], raw[4], raw[5], raw[6], raw[7], raw[8], raw[9], raw[10], raw[11], raw[12], raw[13], raw[14], raw[15]))
    }
    /// A 64-bit seed from text (the first bytes of its SHA-256), for seeded spreads and doubles.
    public static func seed(_ text: String) -> UInt64 {
        let id = uuid(text).uuid
        return [id.0, id.1, id.2, id.3, id.4, id.5, id.7, id.9].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
}

/// Runs the 59 melody analyser over a whole take (worker thread; never the audio thread).
public enum VoiceTakeAnalyzer {
    /// Bump when the notes for the same samples change; older data is re-analysed and its edits kept.
    public static let version = 1

    public struct Result: Equatable, Sendable {
        public var notes: [SungNote]
        public var frames: VoiceTakeFrames
        public var quality: VoiceTakeQuality
    }

    /// Mono samples at `rate` (44.1 or 48 kHz; up to 600 s). Nil when the analyser cannot start.
    /// `progress` hears the seconds analysed so far, about every five seconds of audio.
    public static func analyze(_ mono: [Float], rate: Double, assetID: UUID, progress: (@Sendable (Double) -> Void)? = nil) -> Result? {
        let seconds = Double(mono.count) / max(1, rate)
        guard !mono.isEmpty, rate.isFinite, rate >= 8000,
              let analyzer = lg_voice_create(rate, Int32(LG_VOICE_MELODY), Int32(min(Double(LG_VOICE_MAX_SECONDS), max(1, ceil(seconds + 0.5))))) else { return nil }
        defer { lg_voice_destroy(analyzer) }
        mono.withUnsafeBufferPointer { buffer in
            var start = 0, reported = 0.0
            while start < buffer.count {
                let count = min(8192, buffer.count - start)
                guard let base = buffer.baseAddress, lg_voice_push(analyzer, base + start, Int32(count)) == 1 else { break }
                start += count
                let done = Double(start) / rate
                if let progress, done - reported >= 5 { reported = done; progress(done) }
            }
        }
        _ = lg_voice_finish(analyzer)
        var frames = [LGVoiceFrame](repeating: LGVoiceFrame(), count: Int(lg_voice_frames(analyzer, nil, 0)))
        let frameCount = frames.withUnsafeMutableBufferPointer { Int(lg_voice_frames(analyzer, $0.baseAddress, Int32($0.count))) }
        frames = Array(frames.prefix(max(0, frameCount)))
        var onsets = [LGVoiceOnset](repeating: LGVoiceOnset(), count: Int(lg_voice_onset_features(analyzer, nil, 0)))
        let onsetCount = onsets.withUnsafeMutableBufferPointer { Int(lg_voice_onset_features(analyzer, $0.baseAddress, Int32($0.count))) }
        onsets = Array(onsets.prefix(max(0, onsetCount)))
        var raw = [LGVoiceNote](repeating: LGVoiceNote(), count: Int(lg_voice_notes(analyzer, nil, 0)))
        let noteCount = raw.withUnsafeMutableBufferPointer { Int(lg_voice_notes(analyzer, $0.baseAddress, Int32($0.count))) }
        raw = Array(raw.prefix(max(0, noteCount)))
        let takeFrames = VoiceTakeFrames(f0: frames.map(\.f0), voiced: frames.map(\.voicedProb), rms: frames.map(\.rms), highRatio: frames.map(\.highRatio),
                                         flatness: frames.map(\.flatness),
                                         onsets: onsets.map { VoiceTakeOnset(time: $0.time, strength: $0.strength, peakDB: $0.peakDB, lowRatio: $0.lowRatio, centroid: $0.centroid,
                                                                            flatness: $0.flatness, highRatio: $0.highRatio, zcr: $0.zcr, decay: $0.decay) })
        let notes = sungNotes(raw, duration: seconds, assetID: assetID)
        return Result(notes: notes, frames: takeFrames, quality: quality(notes: notes, frames: takeFrames))
    }

    /// Analyser notes as `SungNote`s with stable ids, clipped to the take.
    static func sungNotes(_ raw: [LGVoiceNote], duration: Double, assetID: UUID) -> [SungNote] {
        var result: [SungNote] = []
        for (index, note) in raw.enumerated() {
            let onset = max(0, Double(note.onset)), length = min(Double(note.duration), duration - onset)
            guard length > 0.01, note.pitch.isFinite, (0...127).contains(Double(note.pitch)), result.count < VoiceTakeData.maximumNotes else { continue }
            let id = StableID.uuid("voice-note|\(assetID.uuidString)|\(index)|\(Int((onset * 1000).rounded()))")
            result.append(SungNote(id: id, onset: onset, duration: length, pitch: Double(note.pitch),
                                   confidence: max(0, min(1, Double(note.confidence.isFinite ? note.confidence : 0)))))
        }
        return result
    }

    /// The studio's notices: unsure notes, polyphony (loud frames the pYIN decoder could not call one
    /// voice), silence.
    public static func quality(notes: [SungNote], frames: VoiceTakeFrames) -> VoiceTakeQuality {
        let loud = frames.rms.indices.filter { frames.rms[$0] > 0.01 }
        var polyphonic = false
        if loud.count >= 100 {
            let unvoiced = loud.filter { frames.voiced[$0] < 0.35 && frames.flatness[$0] < 0.3 }.count
            polyphonic = Double(unvoiced) > 0.55 * Double(loud.count)
        }
        return VoiceTakeQuality(unsureNotes: notes.filter(\.isUnsure).count, polyphonic: polyphonic, silent: notes.isEmpty)
    }
}
