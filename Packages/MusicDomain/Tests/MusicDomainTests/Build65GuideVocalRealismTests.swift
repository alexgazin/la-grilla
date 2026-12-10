import AudioDSP
import Foundation
import Testing
@testable import MusicDomain

/// 66 · The guide vocal sings more like a person (the musician tester: "vocals matter most"). Our formant synth, no AI:
/// legato glides that prepare and overshoot, vibrato only on longer notes and only after 250–400 ms, a wandering
/// vibrato rate and depth, slow pitch drift and amplitude flutter, brighter when louder and breathier when softer, a
/// gentle decay at phrase ends, and a quiet breath before a phrase that follows a rest. Deterministic for a seed.
@Suite struct Build65GuideVocalRealismTests {
    static let lexicon: EnglishLexicon = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Resources/Voice/en-lexicon.txt").standardized
        return EnglishLexicon(text: (try? String(contentsOf: url, encoding: .utf8)) ?? "")
    }()

    /// A melody track singing `lines` (syllables and "_" melismas, nil = a rest of that length): (syllable, beats).
    static func song(_ lines: [(String?, Double)], bpm: Double = 96, base: Int = 57, contour: [Int]) throws -> Project {
        var project = Project.demo()
        project.bpm = bpm
        try project.addMelody()
        let index = try #require(project.tracks.firstIndex { $0.role == .melody })
        var notes: [NoteEvent] = []
        var tick = 0, step = 0
        for (syllable, beats) in lines {
            let length = Int(beats * Double(ppq))
            if let syllable {
                var note = NoteEvent(tick: tick, duration: length, pitch: base + contour[step % contour.count], velocity: 92 + (step % 3) * 6)
                note.syllable = syllable
                notes.append(note)
                step += 1
            }
            tick += length
        }
        let bars = (tick + barTicks - 1) / barTicks
        var pattern = Pattern(length: bars * barTicks)
        pattern.notes = notes
        project.patterns.append(pattern)
        project.tracks[index].clips = [Clip(patternID: pattern.id, start: 0, length: bars * barTicks)]
        project.tracks[index].guideVoice = GuideVoiceSettings(enabled: true, preset: .soft)
        try project.validate()
        return project
    }

    /// "Ветер летит над рекой, / тихо поёт о тебе": two phrases (a half-bar rest splits them).
    static func russian() throws -> Project {
        try song([("ве", 0.5), ("тер", 0.5), ("ле", 0.5), ("тит", 0.5), ("над", 0.5), ("ре", 0.5), ("кой", 2), (nil, 2),
                  ("ти", 0.5), ("хо", 0.5), ("по", 0.5), ("ёт", 1), ("о", 0.5), ("те", 0.5), ("бе", 3)],
                 contour: [0, 3, 5, 7, 5, 3, 0, 7, 8, 7, 5, 3, 2, 0])
    }

    /// "Hold me close and never let me go, / I can feel the night": one phrase with a breath in its rest.
    static func english() throws -> Project {
        try song([("hold", 1), ("me", 0.5), ("close", 1), ("and", 0.5), ("nev", 0.5), ("er", 0.5), ("let", 0.5), ("me", 0.5), ("go", 2.5), (nil, 1.5),
                  ("I", 0.5), ("can", 0.5), ("feel", 1), ("the", 0.5), ("night", 3)],
                 base: 55, contour: [0, 2, 4, 5, 7, 5, 4, 2, 0, 4, 5, 7, 9, 7])
    }

    /// The song's guide phrases rendered and laid on one timeline as live playback places them.
    static func sing(_ project: Project, rate: Int = 48_000) throws -> [Float] {
        let secondsPerTick = 60.0 / project.bpm / Double(ppq)
        var out: [Float] = []
        for phrase in GuideVoice.phrases(project, lexicon: lexicon) {
            let samples = try #require(GuideVoice.render(phrase, bpm: project.bpm, rate: rate))
            let lead = GuideVoice.kernelInput(phrase, bpm: project.bpm).notes[0].start
            let at = max(0, Int(((Double(phrase.startTick) * secondsPerTick) - lead + 0.5) * Double(rate)))
            if out.count < at + samples.count { out += [Float](repeating: 0, count: at + samples.count - out.count) }
            for (offset, sample) in samples.enumerated() { out[at + offset] += sample }
        }
        return out
    }

    /// 16-bit mono WAV.
    static func wav(_ samples: [Float], rate: Int) -> Data {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + samples.count * 2))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(rate)); append(UInt32(rate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(samples.count * 2))
        for sample in samples { append(Int16(max(-32767, min(32767, (sample * 32767).rounded())))) }
        return data
    }

    /// The track's one phrase, its render and the synth's input (note starts are the beats, in render seconds).
    static func phrase(_ project: Project) throws -> (phrase: GuidePhrase, audio: [Float], notes: [LGSingNote]) {
        let phrase = try #require(GuideVoice.phrases(project, lexicon: lexicon).first)
        return (phrase, try #require(GuideVoice.render(phrase, bpm: project.bpm, rate: 48_000)), GuideVoice.kernelInput(phrase, bpm: project.bpm).notes)
    }

    static func rms(_ audio: [Float], from: Double, to: Double) -> Double {
        let first = max(0, Int(from * 48_000)), last = min(audio.count, Int(to * 48_000))
        guard last > first else { return 0 }
        return sqrt(audio[first..<last].reduce(0.0) { $0 + Double($1 * $1) } / Double(last - first))
    }

    static func db(_ ratio: Double) -> Double { 20 * log10(max(ratio, 1e-12)) }

    /// Cents of the pitch frames in [from, to) against `midi`.
    static func cents(_ frames: [PitchFrame], from: Double, to: Double, midi: Double) -> [Double] {
        frames.filter { $0.time >= from && $0.time < to }.compactMap(\.midi).map { ($0 - midi) * 100 }
    }

    static func wobble(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let mean = values.reduce(0, +) / Double(values.count)
        return sqrt(values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count))
    }

    @Test func sameInputSingsTheSameTake() throws {
        let project = try Self.russian()
        let first = try Self.sing(project), second = try Self.sing(project)
        #expect(first == second, "A cached take stays exact")
        // Each phrase has its own voice (vibrato, seed), always the same for the same phrase.
        let voices = GuideVoice.phrases(project, lexicon: Self.lexicon).map { GuideVoice.voice($0, bpm: project.bpm) }
        #expect(Set(voices.map(\.seed)).count == voices.count)
        #expect(voices.allSatisfy { (5.29...6.01).contains($0.vibratoHz) && (18...30).contains($0.vibratoCents) })
    }

    /// Four short "la" on one pitch, then a long note a step up: steady short notes, vibrato only well into the long one.
    @Test func vibratoOnlyOnLongNotesAndOnlyAfterItsOnset() throws {
        let project = try Self.song([("la", 0.5), ("la", 0.5), ("la", 0.5), ("la", 0.5), ("la", 3)], contour: [0, 0, 0, 0, 2])
        let (_, audio, notes) = try Self.phrase(project)
        let frames = try VoiceAnalyzer.frames(audio, sampleRate: 48_000)
        let short = notes.prefix(4).map { Self.wobble(Self.cents(frames, from: $0.start + 0.05, to: $0.start + 0.2, midi: Double($0.pitch))) }
        let long = try #require(notes.last)
        let end = long.start + long.duration
        let early = Self.wobble(Self.cents(frames, from: long.start + 0.12, to: long.start + 0.24, midi: Double(long.pitch)))
        let late = Self.cents(frames, from: long.start + 0.9, to: end - 0.1, midi: Double(long.pitch))
        // Rate from the upward crossings of the line around its running mean (170 ms).
        var crossings: [Double] = []
        let centred = { (i: Int) -> Double in late[i] - late[(i - 8)...(i + 8)].reduce(0, +) / 17 }
        for i in 8..<max(8, late.count - 9) where centred(i) < 0 && centred(i + 1) >= 0 {
            crossings.append((Double(i) + centred(i) / (centred(i) - centred(i + 1))) * 0.01)
        }
        let rate = crossings.count >= 2 ? Double(crossings.count - 1) / (crossings.last! - crossings.first!) : 0
        print("guide vocal · vibrato: short notes wobble ≤ \(String(format: "%.1f", short.max() ?? 0)) cents; long note \(String(format: "%.1f", early)) cents in its first 250 ms, \(String(format: "%.1f", Self.wobble(late))) cents later at \(String(format: "%.2f", rate)) Hz")
        #expect(short.allSatisfy { $0 <= 6 }, "No vibrato on short notes")
        #expect(early <= 6, "No vibrato in a long note's first 250 ms")
        #expect(Self.wobble(late) >= 7, "A long note has vibrato")
        #expect((4.8...6.8).contains(rate), "Vibrato at a singer's rate")
    }

    /// A breath fills a long rest inside a phrase, quietly, and ends before the next consonant; a short rest has none.
    @Test func aBreathOnlyAfterALongRest() throws {
        // "la", a beat's rest (625 ms), "la", a dotted sixteenth's rest (234 ms), "la".
        let project = try Self.song([("la", 1), (nil, 1), ("la", 1), (nil, 0.375), ("la", 1)], contour: [0, 2, 0])
        let (phrase, audio, notes) = try Self.phrase(project)
        #expect(phrase.breathes && GuideVoice.lead(phrase) == GuideVoice.leadSeconds)
        let onset = try #require(phrase.syllables.first.map(GuideVoice.onsetLead))
        #expect(onset > 0.04 && onset < 0.08, "The \"l\" leads its beat")
        let voice = Self.rms(audio, from: notes[0].start + 0.15, to: notes[0].start + 0.45)
        // The phrase's opening breath, in the render's lead, and the breath in the long rest.
        for note in notes.prefix(2) {
            let breath = Self.rms(audio, from: note.start - onset - 0.3, to: note.start - onset - 0.05)
            let gap = Self.rms(audio, from: note.start - onset - 0.035, to: note.start - onset - 0.005)
            print("guide vocal · breath \(String(format: "%.1f", Self.db(breath / voice))) dB under the voice, then \(String(format: "%.1f", Self.db(gap / voice))) dB before the consonant")
            #expect((-42.0 ... -22.0).contains(Self.db(breath / voice)), "A quiet breath")
            #expect(gap <= 0.3 * breath, "The breath ends before the consonant, never on the beat")
        }
        let shortRest = Self.rms(audio, from: notes[1].start + notes[1].duration + 0.08, to: notes[2].start - onset - 0.01)
        #expect(Self.db(shortRest / voice) < -50, "No breath in a short rest")
        #expect(Self.rms(audio, from: 0, to: 0.03) == 0, "The render starts in silence")
    }

    /// A phrase split from the one before at a part boundary with no rest has no time to breathe: its render starts
    /// with room for its consonants only, and its cache key says so.
    @Test func aPhraseWithoutARestDoesNotBreathe() throws {
        var project = try Self.song([("la", 1), ("la", 1), ("la", 1), ("la", 1), ("la", 1), ("la", 1), ("la", 1), ("la", 1)], contour: [0, 2, 4, 2])
        project.sections = [Section(name: "Verse", start: 0, length: barTicks), Section(name: "Chorus", start: barTicks, length: barTicks)]
        let phrases = GuideVoice.phrases(project, lexicon: Self.lexicon)
        #expect(phrases.map(\.breathes) == [true, false])
        let tight = try #require(phrases.last)
        #expect(GuideVoice.lead(tight) == GuideVoice.tightLeadSeconds)
        let input = GuideVoice.kernelInput(tight, bpm: project.bpm)
        #expect(abs(input.notes[0].start - GuideVoice.tightLeadSeconds) < 1e-9)
        var breathing = tight
        breathing.breathes = true
        #expect(GuideVoice.cacheKey(tight, bpm: project.bpm, rate: 48_000) != GuideVoice.cacheKey(breathing, bpm: project.bpm, rate: 48_000))
        let audio = try #require(GuideVoice.render(tight, bpm: project.bpm, rate: 48_000))
        let onset = GuideVoice.onsetLead(tight.syllables[0])
        #expect(Self.rms(audio, from: 0, to: input.notes[0].start - onset - 0.005) == 0, "No breath without a rest")
        // Live playback places the render by its own lead: the first beat lands on the phrase's tick.
        let cache = Build65GuideVocalTests.Cache(ids: Dictionary(uniqueKeysWithValues: phrases.map { (GuideVoice.cacheKey($0, bpm: project.bpm, rate: 48_000), UUID()) }), lexicon: Self.lexicon)
        let plan = GuideVoice.withGuideLane(AudioTrackKernel.Plan(clips: [], lanes: []), project: project, cache: cache)
        let secondsPerTick = 60.0 / project.bpm / Double(ppq)
        #expect(plan.clips.count == 2)
        for (clip, phrase) in zip(plan.clips, phrases) {
            let beat = clip.startTick + GuideVoice.lead(phrase) / secondsPerTick
            #expect(abs(beat - Double(phrase.startTick)) < 1e-6 || clip.startTick == 0)
        }
    }

    /// A whole generated song's guide vocal: every sample finite, the peak where the guide sings it (−6 dBFS).
    @Test func noClippingOrNaNInAWholeSong() throws {
        let project = try Build65GuideVocalTests.builder(Build65GuideVocalTests.songForm, vocal: true)
        let phrases = GuideVoice.phrases(project, lexicon: Self.lexicon)
        #expect(!phrases.isEmpty)
        for phrase in phrases {
            let audio = try #require(GuideVoice.render(phrase, bpm: project.bpm, rate: 48_000))
            let peak = audio.map { abs($0) }.max() ?? 0
            #expect(audio.allSatisfy(\.isFinite) && peak <= Float(pow(10, -6.0 / 20)) + 1e-6 && peak > 0.3)
        }
    }

    /// Renders the two phrases; with GRILLA_VOX_DIR set, writes them there for listening (GRILLA_VOX_TAG names them).
    @Test func russianAndEnglishPhrasesSing() throws {
        for (name, project) in [("ru", try Self.russian()), ("en", try Self.english())] {
            let phrases = GuideVoice.phrases(project, lexicon: Self.lexicon)
            #expect(phrases.count == (name == "ru" ? 2 : 1), "\(name): phrases")
            let audio = try Self.sing(project)
            #expect(audio.allSatisfy(\.isFinite) && (audio.map { abs($0) }.max() ?? 0) > 0.1)
            if let directory = ProcessInfo.processInfo.environment["GRILLA_VOX_DIR"] {
                let tag = ProcessInfo.processInfo.environment["GRILLA_VOX_TAG"] ?? "now"
                try Self.wav(audio, rate: 48_000).write(to: URL(fileURLWithPath: directory).appendingPathComponent("guide-\(name)-\(tag).wav"))
            }
        }
    }
}
