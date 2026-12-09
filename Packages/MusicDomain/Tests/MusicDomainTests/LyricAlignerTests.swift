import Testing
import Foundation
import AudioDSP
import VoiceCorpus
@testable import MusicDomain

/// 60 · Group H: words under sung notes, and their export as MIDI lyric events and MusicXML
/// `syllabic` (architect A6, B2).
struct LyricAlignerTests {
    /// The SUNG corpus with its articulation labels as pseudo-syllables: /t/ "ta", /s/ "sa", /m/ "ma",
    /// a voiced dip "da", a breath "a"; legato steps and slides continue the syllable (a melisma). A
    /// lyric line starts after each rest of 200 ms or more. At least 90 % of the syllables must land on
    /// the analysed note that starts where their sung note starts.
    @Test func syllablesLandOnTheirSungNotesInTheSyntheticCorpus() throws {
        var total = 0, correct = 0
        for seed in UInt32(1)...UInt32(10) {
            var spec = LGCorpusSpec()
            spec.kind = Int32(LG_CORPUS_SUNG); spec.seed = seed * 7 + 60; spec.sampleRate = 48_000; spec.seconds = 16; spec.voice = Int32(seed % 2)
            // The last two clips are noisy (20 dB SNR) and in a small room.
            if seed > 8 { spec.snrDB = 20; spec.reverb = 1 }
            let length = Int(lg_corpus_length(&spec))
            var audio = [Float](repeating: 0, count: length)
            var events = [LGCorpusEvent](repeating: LGCorpusEvent(), count: 512)
            var eventCount: Int32 = 0
            _ = audio.withUnsafeMutableBufferPointer { samples in
                events.withUnsafeMutableBufferPointer { lg_corpus_render(&spec, samples.baseAddress, Int32(length), $0.baseAddress, 512, &eventCount, nil, 0) }
            }
            let truth = events.prefix(Int(eventCount)).filter { $0.type == Int32(LG_CORPUS_EVENT_NOTE) }
            var syllables: [LyricAligner.Syllable] = [], onsets: [Double] = []
            var previousEnd = -1.0
            for event in truth {
                let rest = Double(event.onset) - previousEnd
                previousEnd = Double(event.offset)
                let text: String
                switch Int(event.label) {
                case Int(LG_CORPUS_ART_T): text = "ta"
                case Int(LG_CORPUS_ART_S): text = "sa"
                case Int(LG_CORPUS_ART_M): text = "ma"
                case Int(LG_CORPUS_ART_DIP): text = "da"
                case Int(LG_CORPUS_ART_LEGATO), Int(LG_CORPUS_ART_SLIDE): if !syllables.isEmpty && rest < 0.05 { continue }; text = "a"
                default: text = "a"
                }
                syllables.append(LyricAligner.Syllable(text: text, lineStart: syllables.isEmpty || rest >= 0.2))
                onsets.append(Double(event.onset))
            }
            let analysis = try #require(VoiceTakeAnalyzer.analyze(audio, rate: 48_000, assetID: UUID()))
            let notes = analysis.notes
            let result = LyricAligner.align(syllables, evidence: LyricAligner.evidence(notes.map { ($0.onset, $0.duration) }, frames: analysis.frames))
            for (index, onset) in onsets.enumerated() {
                total += 1
                if let note = result.notes[index], abs(notes[note].onset - onset) <= 0.08 { correct += 1 }
                else if ProcessInfo.processInfo.environment["LG_LYRIC_DEBUG"] != nil {
                    let near = notes.min { abs($0.onset - onset) < abs($1.onset - onset) }
                    print("seed \(seed) syllable \(index) \(syllables[index].text) line=\(syllables[index].lineStart) truth=\(onset) placed=\(result.notes[index].map { notes[$0].onset } ?? -1) nearest=\(near?.onset ?? -1)")
                }
            }
            if ProcessInfo.processInfo.environment["LG_LYRIC_DEBUG"] != nil {
                let ev = LyricAligner.evidence(notes.map { ($0.onset, $0.duration) }, frames: analysis.frames)
                for (j, n) in notes.enumerated() {
                    let e = ev[j]
                    print(String(format: "  note %2d %.3f %.3f p%.1f art %.2f P%.2f F%.2f N%.2f V%.2f rest %.2f -> %@", j, n.onset, n.duration, n.pitch, e.articulated, e.plosive, e.fricative, e.nasal, e.vowel, e.restBefore, result.texts[j] ?? "·"))
                }
                for event in truth { print(String(format: "  truth %.3f-%.3f p%.1f label %d", event.onset, event.offset, event.pitch, event.label)) }
            }
        }
        let share = Double(correct) / Double(max(1, total))
        if ProcessInfo.processInfo.environment["LG_LYRIC_DEBUG"] != nil { print("lyric alignment: \(correct) of \(total)") }
        #expect(total > 130)
        #expect(share >= 0.9, "syllables on their notes: \(correct) of \(total) (\(share))")
    }

    @Test func russianAndEnglishLinesWithMelismasAndBreaks() {
        let words = LyricAligner.syllables("любовь моя\nпой со мной")
        #expect(words.map(\.text) == ["лю-", "бовь", "мо-", "я", "пой", "со", "мной"])
        #expect(words.map(\.lineStart) == [true, false, false, false, true, false, false])
        #expect(words.map(\.consonant) == [.nasal, .voicedPlosive, .nasal, .vowel, .plosive, .fricative, .nasal])
        // Nine notes: note 2 is a legato step (a melisma on "бовь"), a rest before note 6.
        func note(_ onset: Double, articulated: Double, rest: Double, _ consonant: LyricAligner.Consonant) -> LyricAligner.Evidence {
            LyricAligner.Evidence(onset: onset, duration: 0.3, articulated: articulated, plosive: consonant == .plosive ? 0.9 : 0.1,
                                  fricative: consonant == .fricative ? 0.9 : 0.1, nasal: consonant == .nasal ? 0.8 : 0.2,
                                  vowel: max(1 - articulated, consonant == .vowel ? 0.7 : 0), restBefore: rest)
        }
        let evidence = [note(0, articulated: 1, rest: 10, .nasal), note(0.35, articulated: 1, rest: 0.05, .plosive), note(0.7, articulated: 0, rest: 0, .vowel),
                        note(1.0, articulated: 0.9, rest: 0.02, .nasal), note(1.35, articulated: 0.2, rest: 0.03, .vowel), note(2.0, articulated: 1, rest: 0.4, .plosive),
                        note(2.35, articulated: 1, rest: 0.05, .fricative), note(2.7, articulated: 1, rest: 0.05, .nasal), note(3.05, articulated: 0, rest: 0, .vowel)]
        let result = LyricAligner.align(words, evidence: evidence)
        #expect(result.texts == ["лю-", "бовь", "_", "мо-", "я", "пой", "со", "мной", "_"])
        #expect(result.extra == 0)
        let english = LyricAligner.syllables("Shine on me")
        #expect(english.map(\.consonant) == [.fricative, .vowel, .nasal])
    }

    @Test func fitJoinsExtraSyllablesInsideWordsFirst() {
        let words = LyricAligner.syllables("мо-ло-ко и хлеб")
        #expect(words.count == 5)
        let fitted = LyricAligner.fit(words, notes: 4)
        #expect(fitted.map(\.text) == ["мо-", "локо", "и", "хлеб"])
        #expect(fitted.count == 4 && LyricAligner.fit(words, notes: 9) == words)
        #expect(LyricAligner.fitSummary(syllables: 32, notes: 30) == (2, false) && LyricAligner.fitSummary(syllables: 30, notes: 32).fits)
        // More syllables than notes without fitting: the extra ones are reported, never forced on.
        let short = LyricAligner.align(words, evidence: (0..<3).map { LyricAligner.Evidence(onset: Double($0), duration: 0.4, articulated: 1, restBefore: 0.1) })
        #expect(short.extra == 2 && short.texts.allSatisfy { $0 != nil })
    }

    @Test func wordsLandOnTheVocalTrackAndOneUndoRestoresThem() throws {
        let notes = VocalFixtures.notes([60, 62, 64, 65, 67], length: 0.3, step: 0.5)
        var (project, id) = try VocalFixtures.song(notes: notes)
        let section = project.sections[0]
        let track = try #require(project.audioTracks?.first { $0.id == id })
        let before = project
        let counts = LyricAligner.apply(lyrics: "на ре ке\nты и я", section: section, track: track, to: &project, frames: { _ in nil })
        #expect(counts.syllables == 6 && counts.notes == 5)
        let sung = project.voiceTakes![0].notes.map(\.syllable)
        #expect(sung.compactMap { $0 }.count == 5)
        AudioTrackEditing.normalize(&project)
        try project.validate()
        var fitted = before
        LyricAligner.apply(lyrics: "на ре ке\nты и я", section: section, track: track, to: &fitted, frames: { _ in nil }, fitting: true)
        #expect(fitted.voiceTakes![0].notes.compactMap(\.syllable).count == 5)
        // The teleprompter: lines start at the note of their first syllable, else bar by bar.
        var timed = before
        timed.sections[0].lyrics = "на ре ке\nты и"
        LyricAligner.apply(lyrics: "на ре ке\nты и", section: timed.sections[0], track: track, to: &timed, frames: { _ in nil })
        let placed = SyllableEditing.slots(timed, track: track, section: timed.sections[0])
        #expect(LyricAligner.lineStarts(timed, section: timed.sections[0], track: track).map(\.tick) == [placed[0].tick, placed[3].tick])
        let even = LyricAligner.lineStarts(timed, section: timed.sections[0], track: nil)
        #expect(even.map(\.tick) == [0, 2 * barTicks] && even.map(\.text) == ["на ре ке", "ты и"])
    }

    @Test func syllablesAreEditedByHand() {
        let texts: [String?] = ["лю-", "бовь", "мо-", "я", nil, nil]
        #expect(SyllableEditing.apply(.moveRight, at: 1, to: texts) == ["лю-", nil, "бовь", "мо-", "я", nil])
        #expect(SyllableEditing.apply(.moveLeft, at: 1, to: texts) == nil, "the previous note already sings")
        #expect(SyllableEditing.apply(.moveLeft, at: 2, to: ["a", nil, "b", nil]) == ["a", "b", nil, nil])
        #expect(SyllableEditing.apply(.stretch, at: 1, to: texts) == ["лю-", "бовь", "_", "мо-", "я", nil])
        #expect(SyllableEditing.apply(.shiftRestRight, at: 0, to: texts) == ["лю-", nil, "бовь", "мо-", "я", nil])
        #expect(SyllableEditing.apply(.joinNext, at: 0, to: texts) == ["любовь", "мо-", "я", nil, nil, nil])
        #expect(SyllableEditing.apply(.split, at: 0, to: ["моло-", "ко", nil]) == ["мо-", "ло-", "ко"])
        #expect(SyllableEditing.apply(.split, at: 0, to: ["и хлеб", nil]) == ["и", "хлеб"])
        #expect(SyllableEditing.apply(.text("ла"), at: 4, to: texts)?[4] == "ла")
        #expect(SyllableEditing.apply(.moveRight, at: 0, to: ["a", "b"]) == nil, "nothing falls off the end")
    }

    @Test func notesSplitJoinAndBecomeAMelody() throws {
        var notes = VocalFixtures.notes([64.3, 67, 65], length: 0.4, step: 0.5)
        notes[0].syllable = "ла"
        var (project, id) = try VocalFixtures.song(notes: notes)
        var take = project.voiceTakes![0]
        take.setEdit(PitchEdit(note: notes[0].id, center: 64))
        #expect(take.split(notes[0].id) && take.notes.count == 4 && take.edits?.count == 2)
        #expect(take.notes[1].syllable == nil && abs(take.notes[1].onset - 0.3) < 1e-9 && take.notes[0].syllable == "ла")
        #expect(take.join(take.notes[0].id) && take.notes.count == 3 && take.edits?.count == 1 && abs(take.notes[0].duration - 0.4) < 1e-9)
        project.voiceTakes![0].notes[1].syllable = "_"
        let melody = try SungLine.makeMelody(from: id, in: &project)
        try project.validate()
        let track = try #require(project.tracks.first { $0.id == melody })
        #expect(track.role == .melody && track.name == "Voice")
        let pattern = try #require(project.patterns.first { $0.id == track.clips[0].patternID })
        #expect(pattern.notes?.map(\.pitch) == [64, 67, 65] && pattern.notes?.map(\.syllable) == ["ла", nil, nil])
    }

    @Test func vocalFixturesStandForTheirCases() throws {
        let off = VocalFixture.analysis("off-key", seconds: 8, assetID: VocalFixtures.takeID)
        #expect(off.notes.count == 8 && abs(off.notes[0].pitch - 64.32) < 1e-9 && !off.quality.silent && !off.quality.polyphonic)
        #expect(VocalFixture.analysis("silence", seconds: 8, assetID: VocalFixtures.takeID).quality.silent)
        #expect(VocalFixture.analysis("polyphonic", seconds: 8, assetID: VocalFixtures.takeID).quality.polyphonic)
        let noisy = VocalFixture.analysis("noisy", seconds: 8, assetID: VocalFixtures.takeID)
        #expect(noisy.quality.unsureNotes == 8 && noisy.quality.noisy(of: noisy.notes.count))
        var project = Project.demo()
        VocalFixture.prepare("handpan-kurd", project: &project)
        #expect(project.scale?.kind == "kurd" && project.keyRoot == 2)
        VocalFixture.prepare("no-chords", project: &project)
        #expect(ChordTones.timeline(project).isEmpty)
        VocalFixture.prepare("lyrics", project: &project)
        let words = VocalFixture.analysis("lyrics", seconds: 8, assetID: VocalFixtures.takeID)
        #expect(LyricAligner.syllables(project.sections[0].lyrics ?? "").count - words.notes.count == 2)
    }

    @Test func voiceToMIDINotesGetWordsByTheirGaps() {
        let notes = [NoteEvent(tick: 0, duration: 400), NoteEvent(tick: 480, duration: 480), NoteEvent(tick: 960, duration: 400), NoteEvent(tick: 1920, duration: 400)]
        let words = LyricAligner.assign("ла-да\nсвет", to: notes, bpm: 120)
        #expect(words.map(\.syllable) == ["ла-", "да", "_", "свет"])
    }

    @Test func musicXMLWritesBeginMiddleEndSingleAndExtend() throws {
        var project = Project.demo()
        try project.addMelody(name: "Voice")
        let id = project.tracks[3].clips[0].patternID
        let index = try #require(project.patterns.firstIndex { $0.id == id })
        let texts = ["лю-", "бо-", "вь", "_", "ла"]
        project.patterns[index].notes = texts.enumerated().map { offset, text in
            var note = NoteEvent(tick: offset * 960, duration: 960, pitch: 64 + offset, velocity: 90); note.syllable = text; return note
        }
        let xml = String(decoding: MusicXMLExporter.data(project), as: UTF8.self)
        #expect(xml.contains("<syllabic>begin</syllabic><text>лю</text></lyric>"))
        #expect(xml.contains("<syllabic>middle</syllabic><text>бо</text></lyric>"))
        #expect(xml.contains("<syllabic>end</syllabic><text>вь</text><extend/></lyric>"))
        #expect(xml.contains("<syllabic>single</syllabic><text>ла</text></lyric>") && !xml.contains("<text>_</text>"))
        let marks = LyricSyllabic.marks(["a-", "b", nil, "c-", "_", "d-", "e-", "f"])
        #expect(marks.compactMap { $0?.syllabic } == ["begin", "end", "begin", "middle", "middle", "end"])
        #expect(marks[3]?.extend == true && marks[0]?.extend == false)
    }

    /// The DAW import check's inputs (`.github/workflows/daw-import.yml`, `scripts/ci/daw_import_check.py`):
    /// a sung line with words and a harmony voice, as MIDI and MusicXML, and what an importer must
    /// find in them. Written to `LG_DAW_EXPORT_DIR` when it is set.
    @Test func dawImportFixtures() throws {
        var notes = VocalFixtures.notes([64.1, 65.9, 67.2, 69, 67, 65.1, 64], length: 0.4, step: 0.5)
        for (index, text) in ["лю-", "бо-", "вь", "_", "мо-", "я", "ла"].enumerated() { notes[index].syllable = text }
        var (project, track) = try VocalFixtures.song(notes: notes)
        try HarmonyWriter.addLine(.thirdAbove, track: track, to: &project)
        AudioTrackEditing.normalize(&project)
        let midi = try MIDIExporter.data(project)
        let xml = MusicXMLExporter.data(project)
        let extra = MIDIExtras.extraTracks(project, range: 0..<project.length)
        let lyrics = extra[0].notes.compactMap(\.lyric)
        let marks = LyricSyllabic.marks(MIDISungLine.leadSheetNotes(project).map(\.syllable)).compactMap { $0 }
        let expect: [String: Any] = [
            "midiTracks": project.tracks.count + 1 + extra.count,
            "sungLine": ["name": extra[0].name, "notes": extra[0].notes.count, "lyrics": lyrics],
            "harmony": ["name": extra[1].name, "notes": extra[1].notes.count],
            "musicxml": ["syllabic": marks.map(\.syllabic), "texts": marks.map(\.text), "extends": marks.filter(\.extend).count],
        ]
        #expect(extra.count == 2 && lyrics == ["лю-", "бо-", "вь", "мо-", "я", "ла"])
        #expect(marks.map(\.syllabic) == ["begin", "middle", "end", "begin", "end", "single"] && marks.filter(\.extend).count == 1)
        guard let folder = ProcessInfo.processInfo.environment["LG_DAW_EXPORT_DIR"] else { return }
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try midi.write(to: url.appendingPathComponent("sung-line.mid"))
        try xml.write(to: url.appendingPathComponent("sung-line.musicxml"))
        try JSONSerialization.data(withJSONObject: expect, options: [.prettyPrinted, .sortedKeys]).write(to: url.appendingPathComponent("expect.json"))
    }

    @Test func theSungLineExportsAsMIDILyricsAndAsTheLeadSheet() throws {
        var notes = VocalFixtures.notes([64.1, 66.9, 67.2, 69], length: 0.4, step: 0.5)
        for (index, text) in ["лю-", "бовь", "_", "ла"].enumerated() { notes[index].syllable = text }
        let (project, _) = try VocalFixtures.song(notes: notes)
        let extra = MIDIExtras.extraTracks(project, range: 0..<project.length)
        #expect(extra.count == 1 && extra[0].name == "Voice — sung line" && extra[0].channel == 15)
        #expect(extra[0].notes.map(\.pitch) == [64, 67, 67, 69] && extra[0].notes.map(\.lyric) == ["лю-", "бовь", nil, "ла"])
        let data = try MIDIExporter.data(project)
        let bytes = [UInt8](data)
        #expect(Int(bytes[10]) << 8 | Int(bytes[11]) == project.tracks.count + 2)
        let lyric: [UInt8] = [0xFF, 0x05, UInt8("ла".utf8.count)] + Array("ла".utf8)
        #expect(bytes.indices.contains { bytes[$0...].starts(with: lyric) })
        // An export of bar 2 onwards has no sung notes from bar 1.
        #expect(MIDIExtras.extraTracks(project, range: barTicks..<project.length).isEmpty)
        // No melody track: the sung line is the lead sheet's line, with its words.
        let xml = String(decoding: MusicXMLExporter.data(project), as: UTF8.self)
        #expect(xml.contains("<syllabic>begin</syllabic><text>лю</text>") && xml.contains("<syllabic>end</syllabic><text>бовь</text><extend/>"))
    }
}
