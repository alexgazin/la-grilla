import Foundation

/// 58 · A handpan of its own (C1-lite). Each note is rendered on this iPhone by modal synthesis
/// into an ordinary LGS1 instrument that rings out after note-off, like the gong: 0 MB in the app,
/// no kernel change, and a project carries it as any other modeled sound (`SampleAsset`).
///
/// A note is three partials at f, 2f and 3f (a handpan field is tuned to the octave and the
/// compound fifth). Every partial is a mode whose two split neighbours `beat` Hz above and below
/// make its level breathe at 0.5–2 Hz, the beating of a hand-hammered shell. The neighbours sit
/// symmetrically around the partial, so the pitch stays exactly on f, 2f and 3f. A 4 ms strike
/// noise starts the note; the ding register has a stronger octave. The fundamental rings with a
/// T60 of about 4.5 s, the octave 2.5 s and the fifth 1.5 s. Rendering is deterministic: the same
/// pitch always gives the same bytes.
public enum HandpanVoice {
    public static let rate = 32_000
    /// 13 zones every 3 semitones from C3 to C6; the sampler moves each by at most ±1 semitone.
    public static let zonePitches: [Int] = Array(stride(from: 48, through: 84, by: 3))
    /// English name; the app localizes it. Also the instrument asset's name.
    public static let title = "Handpan"
    /// Length of the strike noise.
    public static let strikeSeconds = 0.004

    /// One partial of a note.
    public struct Partial: Equatable, Sendable {
        /// Multiple of the fundamental: 1, 2 or 3.
        public let ratio: Double
        /// Level relative to the fundamental's.
        public let amplitude: Double
        /// Time for the partial to fall by 60 dB.
        public let t60: Double
        /// Distance of the split neighbours, the beating rate in Hz (0.5…2).
        public let beat: Double
        /// Level of the neighbours against the mode (0…1): how deep the beating breathes.
        public let depth: Double
    }

    /// Seconds rendered for a zone: 4 s at C3 down to 3 s at C6 (the tail rings on past the
    /// sample at about −45 dB and is faded over its last quarter second).
    public static func seconds(pitch: Int) -> Double {
        4.0 - Double(min(max(pitch, 48), 84) - 48) / 36
    }

    /// The partials of `pitch`. Lower notes ring longer; the ding register (C3…A3) has a stronger
    /// octave. The beating rates come from the pitch alone.
    public static func partials(pitch: Int) -> [Partial] {
        let register = Double(min(max(pitch, 48), 84) - 48) / 36
        let ding = min(1, max(0, Double(57 - pitch) / 9))
        func beat(_ index: Int, low: Double, high: Double) -> Double {
            let step = ((pitch &* 37 &+ index &* 11) % 16 + 16) % 16
            return low + (high - low) * Double(step) / 15
        }
        return [
            Partial(ratio: 1, amplitude: 1, t60: 5.0 - 0.8 * register, beat: beat(1, low: 0.9, high: 1.6), depth: 0.22),
            Partial(ratio: 2, amplitude: 0.5 + 0.25 * ding, t60: 2.8 - 0.6 * register, beat: beat(2, low: 0.5, high: 2.0), depth: 0.32),
            Partial(ratio: 3, amplitude: 0.22, t60: 1.7 - 0.4 * register, beat: beat(3, low: 0.5, high: 2.0), depth: 0.38),
        ]
    }

    /// One zone at `pitch`: modes, strike and fades, peak-normalised.
    public static func zone(pitch: Int) throws -> SamplePCM.Zone {
        try Task.checkCancellation()
        let frequency = 440 * pow(2.0, Double(pitch - 69) / 12)
        let length = Int((seconds(pitch: pitch) * Double(rate)).rounded())
        var values = [Double](repeating: 0, count: length)
        let step = 1 / Double(rate)
        for (index, partial) in partials(pitch: pitch).enumerated() {
            let omega = 2 * Double.pi * frequency * partial.ratio
            let beatOmega = 2 * Double.pi * partial.beat
            let beatPhase = 0.9 * Double(index + 1) + Double(pitch % 7) * 0.31
            // 60 dB over t60 seconds, applied once per frame.
            let decay = pow(0.001, step / partial.t60)
            var envelope = partial.amplitude
            for frame in 0..<length {
                if frame.isMultiple(of: 65_536) { try Task.checkCancellation() }
                let t = Double(frame) * step
                let breathing = 1 + partial.depth * cos(beatOmega * t + beatPhase)
                values[frame] += envelope * breathing * sin(omega * t)
                envelope *= decay
            }
        }
        // The hand: 4 ms of bright noise that dies away before the shell takes over.
        var noise = UInt32(truncatingIfNeeded: pitch &* 2_654_435_761 &+ 12_345)
        var previous = 0.0
        let strike = Int(strikeSeconds * Double(rate))
        for frame in 0..<min(strike, length) {
            noise = noise &* 1_664_525 &+ 1_013_904_223
            let white = Double(noise) / Double(UInt32.max) * 2 - 1
            let bright = white - 0.6 * previous
            previous = white
            let shape = sin(Double.pi * Double(frame) / Double(strike))
            values[frame] += 0.18 * bright * shape
        }
        let attack = 48, fade = Int(0.25 * Double(rate))
        for frame in 0..<min(attack, length) {
            values[frame] *= 0.5 - 0.5 * cos(Double.pi * Double(frame) / Double(attack))
        }
        for frame in max(0, length - fade)..<length {
            values[frame] *= Double(length - 1 - frame) / Double(fade)
        }
        let peak = values.reduce(0) { max($0, abs($1)) }
        guard peak > 0 else { throw SampleError.invalid }
        let gain = 16_000 / peak
        return SamplePCM.Zone(pitch: pitch, samples: values.map { Int16(clamping: Int(($0 * gain).rounded())) })
    }

    /// Every zone: about 1.46 M frames, 2.9 MB as an instrument asset.
    public static func pcm() throws -> SamplePCM {
        SamplePCM(rate: rate, zones: try zonePitches.map { try zone(pitch: $0) })
    }

    /// The encoded LGS1 instrument (no loops; the asset rings out after note-off).
    public static func instrumentData() throws -> Data {
        try pcm().encode(kind: .instrument)
    }

    /// The instrument as a project asset with its bytes, named `name` (the app passes the
    /// localized "Handpan").
    public static func asset(name: String = title) throws -> (asset: SampleAsset, data: Data) {
        let data = try instrumentData()
        return (try SampleAsset(kind: .instrument, name: name, bytes: data, ringsOut: true), data)
    }
}
