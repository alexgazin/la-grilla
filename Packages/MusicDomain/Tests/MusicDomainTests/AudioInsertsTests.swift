import Testing
import Foundation
import AudioDSP
import VoiceCorpus
@testable import MusicDomain

/// 60 · The vocal chain: the preset tables, mix by words, the kernel mapping, the room rule and the
/// loudness calibration (architect A1.6, B2 `AudioInsertsTests`).
struct AudioInsertsTests {
    // MARK: Tables

    @Test func theSixPresetsAndTheGrid() throws {
        #expect(VocalChainPreset.allCases.map(\.rawValue) == ["clean", "pop", "rap", "warm", "radio", "lofi"])
        // The architect's table (A1.6), make-up apart (calibrated below).
        let rows: [(VocalChainPreset, Double, Double, Double, Double, Double, Double, Double, Double)] = [
            // preset, HPF, de-ess Hz, comp threshold, ratio, attack, release, saturation, room
            (.clean, 80, 6_500, -20, 2, 10, 120, 0, 0.10), (.pop, 100, 6_500, -22, 4, 3, 100, 0.10, 0.18),
            (.rap, 110, 6_000, -24, 6, 2, 60, 0.15, 0.06), (.warm, 70, 5_000, -22, 2.5, 10, 160, 0.20, 0.20),
            (.radio, 300, 5_500, -26, 8, 1, 50, 0.35, 0.05), (.lofi, 200, 0, -24, 4, 5, 150, 0.45, 0.25),
        ]
        for (preset, hpf, deess, threshold, ratio, attack, release, saturation, room) in rows {
            let p = preset.parameters
            #expect(p.highPassHz == hpf && (p.deesser?.frequency ?? 0) == deess && p.compressor.thresholdDB == threshold)
            #expect(p.compressor.ratio == ratio && p.compressor.attackMs == attack && p.compressor.releaseMs == release)
            #expect(p.saturation == saturation && p.room == room, "\(preset)")
            try preset.chain.validate(); try preset.sends.validate()
            #expect(preset.chain.preset == preset && !preset.chain.isEdited && !preset.chain.isNeutral)
        }
        #expect(VocalChainPreset.pop.sends == AudioSends(room: 0.18, delay: 0.10) && VocalChainPreset.radio.sends.delay == 0)
        // 2 × 4: the six chains, the vocoder and the talkbox; ids and art from the design.
        #expect(VocalPresetTile.allCases.count == 8)
        #expect(VocalPresetTile.allCases.map(\.identifier) == ["fx.preset.clean-vocal", "fx.preset.pop", "fx.preset.rap", "fx.preset.warm",
                                                               "fx.preset.radio", "fx.preset.lofi", "fx.preset.vocoder", "fx.preset.talkbox"])
        #expect(VocalPresetTile.allCases.map(\.art) == ["preset-clean-vocal", "preset-pop", "preset-rap", "preset-warm", "preset-radio", "preset-lofi",
                                                        "preset-vocoder", "preset-talkbox"])
        let root = SoundRealismCompatibilityTests.repository
        for tile in VocalPresetTile.allCases {
            let art = root.appendingPathComponent("Resources/Assets.xcassets/\(tile.art).imageset")
            #expect(FileManager.default.fileExists(atPath: art.path), "\(tile.art) is in the asset catalog")
        }
        #expect(VocalPresetTile.vocoder.vocoder == .vocoder && VocalPresetTile.talkbox.vocoder?.mode == 1 && VocalPresetTile.pop.vocoder == nil)
        #expect(VocalPresetTile.vocoder.chain == .clean && VocalPresetTile.talkbox.chain == .clean && VocalPresetTile.radio.chain == .radio)
        // LGVocoder ranges: 8–32 bands for the channel vocoder, the song's chords as the carrier.
        #expect((8...32).contains(VoiceVocoderCheck.bands(.vocoder)) && VocoderPresetValues.vocoder.carrier == 0 && VocoderPresetValues.vocoder.sourceTrack == -1)
        #expect(VocoderPresetValues.talkbox.mode == 1 && (0...1).contains(VocoderPresetValues.talkbox.sibilance))
    }

    @Test func mixByWordsInRussianAndEnglish() {
        let cases: [(String, VocalChainPreset?)] = [
            ("как на радио", .radio), ("сделай голос как по радио", .radio), ("radio vocal", .radio), ("like a telephone", .radio),
            ("теплее", .warm), ("голос тёплый", .warm), ("warmer vocal", .warm), ("softer", .warm),
            ("lo-fi vocal", .lofi), ("lofi", .lofi), ("lo fi please", .lofi), ("лоу-фай", .lofi), ("как старая кассета", .lofi), ("vintage tape", .lofi),
            ("рэп", .rap), ("как в хип-хопе", .rap), ("rap vocal", .rap), ("hip hop", .rap), ("плотнее", .rap),
            ("поп", .pop), ("pop vocal", .pop), ("ярче", .pop), ("попсово", .pop),
            ("чистый голос", .clean), ("clean", .clean), ("natural", .clean), ("разборчиво", .clean),
            ("громче барабаны", nil), ("popular", nil), ("", nil), ("hello fine", nil), ("радиус", nil),
        ]
        for (phrase, expected) in cases { #expect(VocalChainPreset.named(phrase) == expected, "\(phrase)") }
    }

    @Test func theKernelMappingOfAChain() throws {
        var project = try Golden59.audio()
        let id = project.audioTracks![0].id
        try AudioTrackEditing.setPreset(.pop, track: id, in: &project)
        #expect(project.schemaVersion == 17 && project.audioTracks![0].inserts == VocalChainPreset.pop.chain)
        try project.validate()
        let plan = AudioTrackKernel.plan(project)
        let strip = plan.lanes[0].strip
        #expect(strip.highPassHz == 100 && strip.eq.count == 4 && strip.eq.map(\.kind) == [1, 1, 3, 0])
        #expect(strip.eq[1].frequency == 3_500 && strip.eq[1].gainDB == 2.5 && strip.eq[2].gainDB == 3)
        #expect(strip.deessHz == 6_500 && strip.deessThresholdDB == -32 && strip.deessMaxDB == 8)
        #expect(strip.compRatio == 4 && strip.compThresholdDB == -22 && strip.compAttackMs == 3 && strip.compReleaseMs == 100 && strip.compKneeDB == 6)
        #expect(strip.compMakeupDB == Float(VocalChainPreset.pop.parameters.compressor.makeupDB))
        #expect(abs(strip.saturation - 0.1) < 1e-6 && abs(strip.sendRoom - 0.18) < 1e-6 && abs(strip.sendDelay - 0.10) < 1e-6 && !strip.stereo)
        // The other two tracks are untouched: dry strips (the 54 path).
        #expect(plan.lanes[1].strip.isDry && plan.lanes[2].strip.isDry)
        // Its LGAudioLane carries every field.
        let lane = plan.lanes[0].kernel
        #expect(lane.highPassHz == 100 && lane.eq.1.kind == 1 && lane.eq.2.kind == 3 && lane.eq.3.kind == 0 && lane.compRatio == 4 && lane.deessMaxDB == 8)
        #expect(lane.gainDB == -4 && lane.audible == 1 && lane.stereo == 0)
        // Bypass: no inserts, the sends stay (the A/B "before").
        var bypassed = project.audioTracks![0].inserts!
        bypassed.bypass = true
        try AudioTrackEditing.setInserts(bypassed, track: id, in: &project)
        let dry = AudioTrackKernel.plan(project).lanes[0].strip
        #expect(dry.highPassHz == 0 && dry.eq.isEmpty && dry.compRatio == 0 && dry.deessMaxDB == 0 && dry.saturation == 0 && dry.sendRoom > 0)
        #expect(project.audioTracks![0].inserts!.isEdited == false, "the A/B switch is not an edit")
        // An edit marks the preset as edited; "No processing" removes the inserts, keeps the sends.
        var edited = VocalChainPreset.pop.chain
        edited.saturation = 0.5
        #expect(edited.isEdited)
        try AudioTrackEditing.setPreset(nil, track: id, in: &project)
        #expect(project.audioTracks![0].inserts == nil && project.audioTracks![0].sends != nil && project.schemaVersion == 17)
        // A disabled EQ or a ratio of 1 sends nothing for that insert.
        var flat = AudioInsertChain(eq: VocalChainPreset.warm.chain.eq, compressor: Compressor(thresholdDB: -20, ratio: 1, attackMs: 5, releaseMs: 100, makeupDB: 6))
        flat.eq?.enabled = false
        let off = AudioTrackKernel.Strip(chain: flat, room: 0, delay: 0, stereo: false)
        #expect(off.isDry)
    }

    @Test func theRoomRuleKeeps59SongsDry() throws {
        var project = try Golden59.audio()
        #expect(project.studioMix != nil)
        // 59 songs with the studio on: every audio lane stays dry, so their bytes do not move.
        for index in project.audioTracks!.indices { #expect(project.roomSend(audioTrack: index) == 0) }
        #expect(AudioTrackKernel.plan(project).lanes.allSatisfy { $0.strip.isDry })
        // A track made in 60 follows the studio's room by its kind; its own value wins.
        project.audioTracks![0].sends = AudioSends()
        project.audioTracks![0].kind = .vocal
        project.studioMix = StudioMix(room: .little, glue: true)
        #expect(project.roomSend(audioTrack: 0) == 0.16)
        project.audioTracks![0].kind = nil
        #expect(project.roomSend(audioTrack: 0) == 0.18)
        project.studioMix = StudioMix(room: .spacious, glue: true)
        #expect(project.roomSend(audioTrack: 0) == 0.30)
        project.audioTracks![0].kind = .vocal
        #expect(project.roomSend(audioTrack: 0) == 0.24)
        project.studioMix = StudioMix(room: .dry, glue: true)
        #expect(project.roomSend(audioTrack: 0) == 0.08)
        project.studioMix = nil
        #expect(project.roomSend(audioTrack: 0) == 0, "no studio, no room unless the track asks")
        project.audioTracks![0].sends = AudioSends(room: 0.4)
        #expect(project.roomSend(audioTrack: 0) == 0.4)
        #expect(project.roomSend(audioTrack: 7) == 0 && project.roomSend(audioTrack: -1) == 0)
        // A new studio track gets AudioSends() and its kind.
        var fresh = try Golden59.audio()
        fresh.audioTracks!.removeLast()
        AudioTrackEditing.normalize(&fresh)
        let vocal = try AudioTrackEditing.addTrack(named: "Lead", kind: .vocal, to: &fresh)
        let track = try #require(fresh.audioTracks?.first { $0.id == vocal })
        #expect(track.kind == .vocal && track.sends == AudioSends() && track.tune == nil && fresh.schemaVersion == 17)
        #expect(fresh.roomSend(audioTrack: fresh.audioTracks!.count - 1) == 0.16)
    }

    // MARK: Calibration (±1 LU of Clean on the corpus voice; studio export ≤ −1 dBTP)

    /// The corpus voices the presets are calibrated on: SUNG, low and high, two seeds each, 48 kHz,
    /// peaks at −6 dBFS, the 100 Hz phone high-pass.
    static func corpusVoices() -> [[Float]] {
        guard lg_corpus_version() > 0 else { return [] }
        return [(60, 0), (61, 1), (62, 0), (63, 1)].map { seed, voice in
            var spec = LGCorpusSpec(kind: Int32(LG_CORPUS_SUNG), seed: UInt32(seed), sampleRate: 48_000, seconds: 16, snrDB: 0, levelDB: -6,
                                    reverb: 0, bleed: 0, highPass: 1, voice: Int32(voice))
            let frames = Int(lg_corpus_length(&spec))
            var audio = [Float](repeating: 0, count: frames)
            var count: Int32 = 0
            let written = Int(lg_corpus_render(&spec, &audio, Int32(frames), nil, 0, &count, nil, 0))
            return Array(audio.prefix(written))
        }
    }

    static func lufs(_ samples: [Float]) -> Double { LoudnessMeter.measure(channels: [samples, samples], rate: 48_000).integratedLUFS }

    /// Each preset's loudness against Clean (LU) on each voice, through the reference strip.
    static func differences(_ makeup: [VocalChainPreset: Double]? = nil) -> [VocalChainPreset: [Double]] {
        let voices = corpusVoices()
        var result: [VocalChainPreset: [Double]] = [:]
        let clean = voices.map { lufs(ReferenceStrip.process($0, preset: .clean)) }
        for preset in VocalChainPreset.allCases {
            var chain = preset.chain
            if let gain = makeup?[preset] { chain.compressor?.makeupDB = gain }
            result[preset] = zip(voices, clean).map { voice, reference in lufs(ReferenceStrip.process(voice, chain: chain)) - reference }
        }
        return result
    }

    @Test func everyPresetLandsWithinOneLUOfClean() throws {
        guard lg_corpus_version() > 0 else { Issue.record("The voice corpus is part of the test build"); return }
        let differences = Self.differences()
        for preset in VocalChainPreset.allCases {
            let values = try #require(differences[preset])
            for value in values { #expect(abs(value) <= 1, "\(preset) is \(value) LU from Clean on a corpus voice") }
        }
        // GRILLA_CALIBRATE_PRESETS=1 prints the make-up each preset needs (paste into VocalChainPreset.makeup).
        if ProcessInfo.processInfo.environment["GRILLA_CALIBRATE_PRESETS"] == "1" {
            for preset in VocalChainPreset.allCases {
                let mean = differences[preset]!.reduce(0, +) / Double(differences[preset]!.count)
                let current = preset.parameters.compressor.makeupDB
                let worst = differences[preset]!.map(abs).max() ?? 0
                print("CALIBRATION \(preset.rawValue): \(String(format: "%+.2f", mean)) LU (worst voice \(String(format: "%.2f", worst))), make-up \(current) → \(String(format: "%.1f", current - mean))")
            }
        }
    }

    @Test func aStudioExportOfEveryPresetStaysUnderMinusOneDBTP() throws {
        guard lg_corpus_version() > 0 else { return }
        let voice = try #require(Self.corpusVoices().first)
        for preset in VocalChainPreset.allCases {
            // The lane at its hottest: 0 dB fader, pushed 6 dB more into the master.
            let processed = ReferenceStrip.process(voice, preset: preset).map { $0 * 2 }
            var left = processed, right = processed
            var ceiling = TruePeakCeiling(sampleRate: 48_000)
            var output: [Float] = []
            var start = 0
            while start < left.count {
                let count = min(4_096, left.count - start)
                var l = Array(left[start..<start + count]), r = Array(right[start..<start + count])
                let ready = ceiling.process(left: &l, right: &r, count: count)
                output += l.prefix(ready)
                start += count
            }
            var zeros = [Float](repeating: 0, count: ceiling.latency), zr = zeros
            let tail = ceiling.process(left: &zeros, right: &zr, count: ceiling.latency)
            output += zeros.prefix(tail)
            left = []; right = []
            #expect(LoudnessMeter.truePeakDBTP(channels: [output, output]) <= -1.0 + 1e-6, "\(preset)")
        }
    }

    /// Once group K's strips are in the kernel, the presets are measured on the real lane: each within
    /// ±1 LU of Clean on the corpus voice, through `lg_audio_submit2`. Until then the kernel refuses a
    /// strip and the reference strip above stands in.
    @Test func theKernelStripMatchesTheCalibration() async throws {
        guard lg_corpus_version() > 0, KernelStrips.available else { return }
        let voice = try #require(Self.corpusVoices().first)
        var levels: [VocalChainPreset: Double] = [:]
        for preset in VocalChainPreset.allCases { levels[preset] = Self.lufs(try KernelStrips.render(voice, chain: preset.chain)) }
        for preset in VocalChainPreset.allCases {
            #expect(abs(levels[preset]! - levels[.clean]!) <= 1, "\(preset) on the kernel strip")
        }
    }
}

/// The LGVocoder band count of a preset (a helper so the expectation reads plainly).
enum VoiceVocoderCheck {
    static func bands(_ values: VocoderPresetValues) -> Int { Int(values.bands) }
}

/// 60 · The kernel's audio strip, when group K's implementation is in this build: a probe submit of a
/// strip the step-0 shim refuses.
enum KernelStrips {
    static let available: Bool = {
        guard let kernel = lg_create(48_000) else { return false }
        defer { lg_destroy(kernel) }
        var lane = AudioTrackKernel.Lane(gainDB: 0, pan: 0, audible: true, strip: AudioTrackKernel.Strip(chain: VocalChainPreset.clean.chain, room: 0, delay: 0, stereo: false)).kernel
        return lg_audio_submit2(kernel, nil, nil, nil, 0, &lane, 1) == 1
    }()

    /// Renders `samples` (48 kHz mono) through one lane with `chain` at a 0 dB fader, centre pan,
    /// no sends; returns the lane's left channel (equal-power centre: −3 dB, the same for every preset).
    static func render(_ samples: [Float], chain: AudioInsertChain) throws -> [Float] {
        guard let kernel = lg_create(48_000) else { throw ExportError.renderUnavailable }
        defer { lg_destroy(kernel) }
        let id = UUID()
        var library = AudioTakeLibrary()
        library.insert(id, samples: samples, rate: 48_000)
        let seconds = Double(samples.count) / 48_000
        let ticks = seconds * 120 / 60 * Double(ppq)
        let clip = AudioTrackEditing.KernelClip(lane: 0, assetID: id, startTick: 0, endTick: ticks, offset: 0, gain: 0, fadeIn: 0, fadeOut: 0)
        let lane = AudioTrackKernel.Lane(gainDB: 0, pan: 0, audible: true, strip: AudioTrackKernel.Strip(chain: chain, room: 0, delay: 0, stereo: false))
        let ok = library.withKernelTakes([id]) { takes in AudioTrackKernel.submit(AudioTrackKernel.Plan(clips: [clip], lanes: [lane]), kernel: kernel, takes: takes) }
        guard ok else { throw ExportError.renderUnavailable }
        let notes: [LGNote] = []
        guard lg_submit_samples_eq(kernel, notes, 0, 120, 0, Int32(ticks.rounded(.up)), 0, 1, nil, nil, nil) != 0 else { throw ExportError.renderUnavailable }
        lg_master(kernel, 0); lg_metronome(kernel, 0)
        lg_seek(kernel, 0); lg_play(kernel, 1)
        var output: [Float] = []
        var left = [Float](repeating: 0, count: 4_096), right = left
        while output.count < samples.count {
            let count = Int32(min(4_096, samples.count - output.count))
            left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in lg_render(kernel, l.baseAddress, r.baseAddress, count) } }
            output += left.prefix(Int(count))
        }
        return output
    }
}

/// 60 · A reference model of the kernel strip's laws (architect A1.3), used to calibrate the preset
/// make-ups on Linux before group K's strip is in the kernel. The order and the laws are the
/// kernel's contract: RBJ high-pass (Q 0.707) → four RBJ bands (`eqDesign`) → de-esser (the
/// `voiceDeess` law: band-pass detector at 1.4 × f, Q 1.2, 2/60 ms envelope, 3 ms smoothing, a high
/// shelf at f cut by the excess over the threshold, at most the maximum) → compressor (the kernel's
/// 10 ms RMS detector, ballistics on the reduction every 8 frames, the soft-knee curve of `Compressor.outputDB`, make-up)
/// → saturation (tanh(g·x)/g with g = 1 + 3·amount: unity at low levels, peaks rounded).
enum ReferenceStrip {
    struct Biquad {
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0, z1 = 0.0, z2 = 0.0
        mutating func run(_ x: Double) -> Double { let y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y }
        static func design(kind: Int, frequency: Double, gainDB: Double, q: Double, rate: Double) -> Biquad {
            let w = 2 * Double.pi * min(frequency, rate * 0.47) / rate
            let c = cos(w), alpha = sin(w) / (2 * q), a = pow(10, gainDB / 40), beta = 2 * sqrt(a) * alpha
            var b = (0.0, 0.0, 0.0), d = (1.0, 0.0, 0.0)
            switch kind {
            case 1: b = (1 + alpha * a, -2 * c, 1 - alpha * a); d = (1 + alpha / a, -2 * c, 1 - alpha / a)
            case 2: b = (a * ((a + 1) - (a - 1) * c + beta), 2 * a * ((a - 1) - (a + 1) * c), a * ((a + 1) - (a - 1) * c - beta))
                    d = ((a + 1) + (a - 1) * c + beta, -2 * ((a - 1) + (a + 1) * c), (a + 1) + (a - 1) * c - beta)
            case 3: b = (a * ((a + 1) + (a - 1) * c + beta), -2 * a * ((a - 1) + (a + 1) * c), a * ((a + 1) + (a - 1) * c - beta))
                    d = ((a + 1) - (a - 1) * c + beta, 2 * ((a - 1) - (a + 1) * c), (a + 1) - (a - 1) * c - beta)
            case 4: b = ((1 + c) / 2, -(1 + c), (1 + c) / 2); d = (1 + alpha, -2 * c, 1 - alpha)
            case 5: b = ((1 - c) / 2, 1 - c, (1 - c) / 2); d = (1 + alpha, -2 * c, 1 - alpha)
            case 6: b = (alpha, 0, -alpha); d = (1 + alpha, -2 * c, 1 - alpha)   // band-pass (detector)
            default: return Biquad()
            }
            if (1...3).contains(kind), gainDB == 0 { return Biquad() }
            return Biquad(b0: b.0 / d.0, b1: b.1 / d.0, b2: b.2 / d.0, a1: d.1 / d.0, a2: d.2 / d.0)
        }
    }

    static func process(_ input: [Float], preset: VocalChainPreset) -> [Float] { process(input, chain: preset.chain) }

    static func process(_ input: [Float], chain: AudioInsertChain, rate: Double = 48_000) -> [Float] {
        let strip = AudioTrackKernel.Strip(chain: chain, room: 0, delay: 0, stereo: false)
        var filters: [Biquad] = []
        if strip.highPassHz > 0 { filters.append(.design(kind: 4, frequency: Double(strip.highPassHz), gainDB: 0, q: 0.7071, rate: rate)) }
        for band in strip.eq where band.kind != 0 {
            filters.append(.design(kind: Int(band.kind), frequency: Double(band.frequency), gainDB: Double(band.gainDB), q: Double(band.q), rate: rate))
        }
        var detector = Biquad.design(kind: 6, frequency: Double(strip.deessHz) * 1.4, gainDB: 0, q: 1.2, rate: rate)
        var shelf = Biquad()
        var deessEnvelope = 0.0, applied = 0.0
        let deessAttack = exp(-1 / (rate * 0.002)), deessRelease = exp(-1 / (rate * 0.06)), smooth = exp(-1 / (rate * 0.003))
        let compressor = chain.bypass == true ? nil : chain.compressor.flatMap { $0.ratio > 1 ? $0 : nil }
        // The kernel strip's compressor (AudioStrip.hpp, group K): a 10 ms mean-square detector, the
        // soft-knee curve every 8 frames with attack/release on the reduction, the gain ramped over 8 frames.
        let attack = 1 - exp(-8 / (rate * (compressor?.attackMs ?? 10) / 1000)), release = 1 - exp(-8 / (rate * (compressor?.releaseMs ?? 100) / 1000))
        let average = 1 - exp(-1 / (rate * 0.01))
        var power = 0.0, reduction = 0.0, gain = 1.0, step = 0.0, counter = 0
        let drive = 1 + 3 * Double(strip.saturation)
        var output = [Float](repeating: 0, count: input.count)
        for index in input.indices {
            var x = Double(input[index])
            for k in filters.indices { x = filters[k].run(x) }
            if strip.deessMaxDB > 0 {
                let band = abs(detector.run(x))
                deessEnvelope = band > deessEnvelope ? deessAttack * deessEnvelope + (1 - deessAttack) * band : deessRelease * deessEnvelope + (1 - deessRelease) * band
                let db = 20 * log10(max(1e-9, deessEnvelope))
                let target = min(Double(strip.deessMaxDB), max(0, db - Double(strip.deessThresholdDB)))
                applied = smooth * applied + (1 - smooth) * target
                if index & 31 == 0 {
                    // New coefficients, the filter's state kept (as `VoiceBiquad.highShelf` does).
                    let state = (shelf.z1, shelf.z2)
                    shelf = .design(kind: 3, frequency: Double(strip.deessHz), gainDB: -applied, q: 0.7071, rate: rate)
                    shelf.z1 = state.0; shelf.z2 = state.1
                }
                x = shelf.run(x)
            }
            if let compressor {
                power += average * (x * x - power)
                if counter & 7 == 0 {
                    let db = 10 * log10(power + 1e-20)
                    let wanted = compressor.outputDB(db) - compressor.makeupDB - db
                    reduction += (wanted < reduction ? attack : release) * (wanted - reduction)
                    step = (pow(10, (reduction + compressor.makeupDB) / 20) - gain) / 8
                }
                counter += 1
                gain += step
                x *= gain
            }
            if strip.saturation > 0 { x = tanh(drive * x) / drive }
            output[index] = Float(x)
        }
        return output
    }
}
