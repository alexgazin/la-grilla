import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 60 · Voice 2.0 (group G, architect B2 `GuideVoiceTests`, `VocoderSettingsTests`): Russian G2P rules, the English
/// lexicon's coverage, the guide's phrases, cache keys and lane, the choir fallback; the vocoder's domain.
struct GuideVoiceTests {
    static let lexicon: EnglishLexicon = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Resources/Voice/en-lexicon.txt").standardized
        return EnglishLexicon(text: (try? String(contentsOf: url, encoding: .utf8)) ?? "")
    }()

    func codes(_ syllables: [SungSyllable]) -> String {
        syllables.map { $0.phones.map(\.description).joined(separator: " ") }.joined(separator: " | ")
    }

    @Test func russianRules() {
        // Iotation at the start and after a vowel; palatalisation by soft vowels and ь; final devoicing.
        #expect(codes(G2P.russian("ель")) == "j' e l'")
        #expect(codes(G2P.russian("моя", syllables: 2)) == "m o | j' a")
        #expect(codes(G2P.russian("любовь", syllables: 2)) == "l' u | b o f'")
        #expect(codes(G2P.russian("день")) == "d' e n'")
        #expect(codes(G2P.russian("сад")) == "s a t", "Final devoicing")
        #expect(codes(G2P.russian("друг")) == "d r u k")
        #expect(codes(G2P.russian("подъезд", syllables: 2)) == "p o d | j' e s t")
        #expect(codes(G2P.russian("жизнь")) == "zh i z' n'", "ж stays hard")
        #expect(codes(G2P.russian("ночь")) == "n o ch'", "ч is always soft")
        #expect(codes(G2P.russian("молоко", syllables: 3)) == "m o | l o | k o", "Vowels are not reduced in singing")
        // Roles: onsets before the vowel, codas after.
        let syllable = G2P.russian("стон")[0]
        #expect(syllable.phones.map(\.role) == [.onset, .onset, .nucleus, .coda])
    }

    @Test func englishLexiconAndFallback() {
        #expect(Self.lexicon.count == 30_000)
        #expect(codes(G2P.english("night", lexicon: Self.lexicon)) == "n a j t")
        #expect(codes(G2P.english("tonight", syllables: 2, lexicon: Self.lexicon)) == "t ax | n a j t")
        #expect(codes(G2P.english("love", lexicon: Self.lexicon)) == "l ah v")
        // A word the lexicon lacks still sings.
        let invented = G2P.english("grillafy", lexicon: Self.lexicon)
        #expect(!invented.isEmpty && invented.allSatisfy { $0.phones.contains { $0.code.isVowel } })
        // Coverage of typical lyrics (the A5 fixture lyrics are group C's; these are ours).
        let lyrics = """
        I can feel the night is calling, every light is falling down
        hold me close and never let me go, we are dancing on the edge of the sound
        tell me what you want and I will give it, all the dreams we had are still alive
        running through the city in the morning, singing like we have nothing left to hide
        """
        let words = lyrics.lowercased().split { !$0.isLetter && $0 != "'" }.map(String.init)
        let known = words.filter { Self.lexicon.contains($0) }.count
        #expect(Double(known) / Double(words.count) >= 0.98, "English lexicon covers ≥ 98 % of lyric tokens")
    }

    @Test func syllablesFromNotes() {
        let sung = G2P.syllables(["лю-", "бовь", "_", "моя"], lexicon: nil)
        #expect(sung.count == 4 - 0 + 0 || sung.count >= 4)
        #expect(sung[2].melisma, "_ holds the vowel")
        #expect(G2P.language(of: "любовь моя") == .ru && G2P.language(of: "my love") == .en && G2P.language(of: "愛してる") == nil)
    }

    func song(lyrics: [String]) throws -> Project {
        var project = Project.demo()
        try project.addMelody()
        let index = try #require(project.tracks.firstIndex { $0.role == .melody })
        var pattern = Pattern(length: barTicks * 2)
        pattern.notes = lyrics.enumerated().map { offset, syllable in
            var note = NoteEvent(tick: offset * 960, duration: 900, pitch: 60 + offset % 5, velocity: 100)
            note.syllable = syllable
            return note
        }
        project.patterns.append(pattern)
        project.tracks[index].clips = [Clip(patternID: pattern.id, start: 0, length: barTicks * 2)]
        project.tracks[index].guideVoice = GuideVoiceSettings(enabled: true, preset: .soft)
        try project.validate()
        return project
    }

    struct Cache: GuideVoiceCache {
        let ids: [String: UUID]
        func take(for key: String) -> UUID? { ids[key] }
    }

    @Test func phrasesCacheKeysAndTheGuideLane() throws {
        let project = try song(lyrics: ["я", "по-", "ю", "те-", "бе", "_", "о", "_"])
        let phrases = GuideVoice.phrases(project, lexicon: Self.lexicon)
        #expect(phrases.count == 1)
        let phrase = try #require(phrases.first)
        #expect(phrase.language == .ru && phrase.notes.count == phrase.syllables.count && phrase.startTick == 0)
        let key = GuideVoice.cacheKey(phrase, bpm: project.bpm, rate: 48_000)
        #expect(key == GuideVoice.cacheKey(phrase, bpm: project.bpm, rate: 48_000) && PackSHA256.isHex(key))
        #expect(key != GuideVoice.cacheKey(phrase, bpm: project.bpm + 1, rate: 48_000), "Tempo is in the key")
        var edited = phrase; edited.notes[0].pitch += 1
        #expect(key != GuideVoice.cacheKey(edited, bpm: project.bpm, rate: 48_000), "Notes are in the key")
        // The vowel lands on the note: the synth input starts each note at its tick.
        let input = GuideVoice.kernelInput(phrase, bpm: project.bpm)
        let secondsPerTick = 60.0 / project.bpm / Double(ppq)
        #expect(abs(input.notes[1].start - (GuideVoice.leadSeconds + 960 * secondsPerTick)) < 1e-9)
        #expect(input.notes[5].phoneCount == 0, "Melisma")
        // Live playback appends the guide lane only for rendered phrases.
        let empty = AudioTrackKernel.plan(project)
        #expect(GuideVoice.withGuideLane(empty, project: project, cache: nil) == empty)
        #expect(GuideVoice.withGuideLane(empty, project: project, cache: Cache(ids: [:])) == empty)
        let id = UUID()
        let lane = GuideVoice.withGuideLane(empty, project: project, cache: Cache(ids: [key: id]), lexicon: Self.lexicon)
        #expect(lane.lanes.count == empty.lanes.count + 1 && lane.clips.last?.assetID == id)
        let melody = try #require(project.tracks.firstIndex { $0.role == .melody })
        #expect(GuideVoice.silencedTrackIndices(project, cache: Cache(ids: [key: id])) == [melody])
        // A song without the switch is untouched.
        var plain = project
        plain.tracks[melody].guideVoice = nil
        #expect(GuideVoice.phrases(plain, lexicon: nil).isEmpty && GuideVoice.silencedTrackIndices(plain, cache: Cache(ids: [key: id])).isEmpty)
    }

    @Test func eightAudioTracksFallBackToTheChoir() throws {
        var project = try song(lyrics: ["la", "la"])
        project.audioTracks = (0..<8).map { AudioTrack(name: "Take \($0)") }
        #expect(GuideVoice.fallsBackToChoir(project))
    }

    @Test func guideVoiceOnlyOnMelodyTracks() throws {
        var project = Project.demo()
        let drums = try #require(project.tracks.firstIndex { $0.role == .drums })
        project.tracks[drums].guideVoice = GuideVoiceSettings()
        #expect(throws: (any Error).self) { try project.validate() }
        // Old songs encode without the key.
        let json = String(decoding: try JSONEncoder().encode(Project.demo()), as: UTF8.self)
        #expect(!json.contains("guideVoice") && !json.contains("vocoder"))
    }

    @Test func vocoderDomain() throws {
        var settings = VocoderSettings.preset(.vocoderChoir)
        try settings.validate()
        let kernel = settings.kernel(sourceTrack: 0, keyRoot: 2)
        #expect(kernel.enabled == 1 && kernel.mode == 0 && kernel.bands == 24 && kernel.carrier == 1 && kernel.wave == VocoderSound.warmPad.wave)
        #expect(kernel.fixedPitch == 50, "The key note in octave 3 when nothing is chosen")
        let talkbox = VocoderSettings.preset(.talkbox).kernel(sourceTrack: 1, keyRoot: 0)
        #expect(talkbox.mode == 1 && talkbox.sourceTrack == 1)
        #expect(VocoderSettings.preset(.robot).kernel(sourceTrack: 0, keyRoot: 0).carrier == 2)
        settings.mix = 1.5
        #expect(throws: (any Error).self) { try settings.validate() }
        // Nil = off; any value makes the song schema 17.
        var track = AudioTrack(name: "Voice")
        #expect(!track.usesAudio2)
        track.vocoder = .preset(.talkbox)
        #expect(track.usesAudio2)
        let project = Project.demo()
        #expect(project.vocoderSourceTrack(.chords) == project.tracks.firstIndex { $0.role == .harmony })
        // Group K's insert: NULL turns it off, and every preset's kernel settings are accepted.
        if let k = lg_create(48_000) {
            #expect(lg_audio_vocoder(k, 0, nil) == 1)
            for preset in VocoderSettings.Preset.allCases {
                var insert = VocoderSettings.preset(preset).kernel(sourceTrack: 0, keyRoot: 2)
                #expect(lg_audio_vocoder(k, 0, &insert) == 1, "\(preset)")
            }
            lg_destroy(k)
        }
    }
}
