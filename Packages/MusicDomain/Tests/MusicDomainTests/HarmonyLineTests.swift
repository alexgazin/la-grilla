import Testing
import Foundation
@testable import MusicDomain

/// 60 · Group H: harmony lines from the chord track, their render plan, and doubles (architect A3, B2).
struct HarmonyLineTests {
    /// The demo's chords are C, Am, F and G, one bar (2 s at 120 BPM) each, in C major.
    static let leadNotes: [(Double, Double, Double)] = [
        (0.1, 0.4, 64), (0.6, 0.4, 67), (1.1, 0.4, 65), (1.6, 0.2, 62),
        (2.1, 0.4, 69), (2.6, 0.4, 72), (3.1, 0.4, 71), (3.6, 0.15, 69),
        (4.1, 0.4, 65), (4.6, 0.4, 67.1), (5.1, 0.4, 72), (5.6, 0.3, 74),
        (6.1, 0.4, 67), (6.6, 0.4, 71), (7.1, 0.4, 74), (7.55, 0.3, 72),
    ]
    static func song() throws -> (Project, UUID) {
        let notes = leadNotes.enumerated().map { index, note in
            SungNote(id: StableID.uuid("lead|\(index)"), onset: note.0, duration: note.1, pitch: note.2, confidence: 0.9)
        }
        return try VocalFixtures.song(notes: notes)
    }
    static func track(_ project: Project, _ id: UUID) throws -> AudioTrack { try #require(project.audioTracks?.first { $0.id == id }) }
    static let rules: [HarmonyInterval] = [.thirdAbove, .thirdBelow, .fifthAbove, .fifthBelow, .sixthAbove, .octaveAbove, .octaveBelow]

    @Test func chordToneLeadsGetChordTonesAndOthersScaleTones() throws {
        let (project, id) = try Self.song()
        let lead = HarmonyWriter.lead(project, track: try Self.track(project, id))
        #expect(lead.count == Self.leadNotes.count)
        let timeline = ChordTones.timeline(project)
        let scale = project.pitchClasses
        var chordLeads = 0
        for interval in Self.rules {
            let notes = HarmonyWriter.notes(interval, lead: lead, project: project)
            #expect(notes.count == lead.count, "\(interval) shadows every note")
            for note in notes {
                let source = try #require(lead.first { $0.note.id == note.source })
                let tones = try #require(ChordTones.span(at: note.tick, in: timeline)).chord
                let classes = ChordTones.highlight(tones).tones
                let up = [.thirdAbove, .fifthAbove, .sixthAbove, .octaveAbove].contains(interval)
                #expect(up ? note.pitch > source.pitch : note.pitch < source.pitch, "\(interval) never crosses the lead")
                #expect(abs(note.pitch - source.pitch) <= 12)
                if classes.contains(source.pitch % 12) && source.duration >= ppq / 2 {
                    chordLeads += 1
                    #expect(classes.contains(note.pitch % 12), "\(interval): \(note.pitch) is a tone of \(tones.symbol) over \(source.pitch)")
                    let distance = abs(note.pitch - source.pitch)
                    switch interval {
                    case .thirdAbove, .thirdBelow: #expect((3...5).contains(distance))
                    case .fifthAbove, .fifthBelow: #expect((5...9).contains(distance))
                    case .sixthAbove: #expect((7...10).contains(distance))
                    default: #expect(distance == 12)
                    }
                } else if ![.octaveAbove, .octaveBelow].contains(interval) {
                    // Octave lines double the lead exactly; every other line moves through the scale.
                    #expect(scale.contains(note.pitch % 12), "\(interval): \(note.pitch) in C major")
                }
            }
        }
        #expect(chordLeads > 40)
    }

    @Test func smallLeadStepsNeverMakeTheHarmonyLeap() throws {
        let (project, id) = try Self.song()
        let lead = HarmonyWriter.lead(project, track: try Self.track(project, id))
        for interval in Self.rules {
            let notes = HarmonyWriter.notes(interval, lead: lead, project: project)
            for (a, b) in zip(notes, notes.dropFirst()) {
                let la = try #require(lead.first { $0.note.id == a.source }), lb = try #require(lead.first { $0.note.id == b.source })
                guard abs(lb.pitch - la.pitch) <= 2 else { continue }
                #expect(abs(b.pitch - a.pitch) <= 5, "\(interval): lead \(la.pitch)→\(lb.pitch), harmony \(a.pitch)→\(b.pitch)")
            }
        }
    }

    @Test func withoutChordsHarmoniesFollowTheScaleAndHandpans() throws {
        var (project, id) = try Self.song()
        project.tracks[0].clips = []
        let lead = HarmonyWriter.lead(project, track: try Self.track(project, id))
        #expect(!HarmonyWriter.hasChords(project, under: lead))
        for interval in [HarmonyInterval.thirdAbove, .fifthBelow, .sixthAbove] {
            for note in HarmonyWriter.notes(interval, lead: lead, project: project) { #expect(project.pitchClasses.contains(note.pitch % 12)) }
        }
        project.keyRoot = 2; project.scale = try #require(ScaleCatalog.kind("kurd")).pitchSet()
        let kurd = project.pitchClasses
        let thirds = HarmonyWriter.notes(.thirdAbove, lead: lead, project: project)
        #expect(thirds.allSatisfy { kurd.contains($0.pitch % 12) } && thirds.count == lead.count)
        // Two scale steps: D Kurd's E (64) → G (67).
        let e = try #require(lead.firstIndex { $0.pitch == 64 })
        #expect(thirds[e].pitch == 67)
    }

    @Test func editedNotesSurviveRebuildAndLinesAreLimited() throws {
        var (project, id) = try Self.song()
        let first = try HarmonyWriter.addLine(.thirdAbove, track: id, to: &project)
        _ = try HarmonyWriter.addLine(.fifthBelow, track: id, to: &project)
        _ = try HarmonyWriter.addLine(.custom, track: id, to: &project)
        #expect(throws: MusicError.self) { try HarmonyWriter.addLine(.octaveBelow, track: id, to: &project) }
        AudioTrackEditing.normalize(&project)
        try project.validate()
        var lines = try #require(try Self.track(project, id).harmonies)
        #expect(lines.map(\.pan) == [-0.35, 0.35, 0])
        let lead = HarmonyWriter.lead(project, track: try Self.track(project, id))
        #expect(lines[2].notes.map(\.pitch) == lead.map(\.pitch), "your own line starts in unison")
        lines[0].notes[3].pitch += 2; lines[0].notes[3].edited = true
        let edited = lines[0].notes[3]
        lines[0].notes.removeLast()
        project.audioTracks![0].harmonies = lines
        HarmonyWriter.rebuildAll(track: id, in: &project)
        let rebuilt = try #require(try Self.track(project, id).harmonies?.first { $0.id == first })
        #expect(rebuilt.notes.contains(edited) && rebuilt.notes.count == lead.count, "the edit stays, the removed note comes back")
        #expect(rebuilt.notes.filter { $0.tick == edited.tick }.count == 1)
        #expect(try ProjectDocument.decode(JSONEncoder().encode(project)) == project)
    }

    @Test func farHarmonyNotesAreCounted() throws {
        let (project, id) = try Self.song()
        let lead = HarmonyWriter.lead(project, track: try Self.track(project, id))
        let sixth = HarmonyLine(interval: .sixthAbove, notes: HarmonyWriter.notes(.sixthAbove, lead: lead, project: project))
        let third = HarmonyLine(interval: .thirdAbove, notes: HarmonyWriter.notes(.thirdAbove, lead: lead, project: project))
        let octave = HarmonyLine(interval: .octaveBelow, notes: HarmonyWriter.notes(.octaveBelow, lead: lead, project: project))
        #expect(HarmonyWriter.farFromVoice(sixth, lead: lead) > 0 && HarmonyWriter.farFromVoice(third, lead: lead) == 0 && HarmonyWriter.farFromVoice(octave, lead: lead) == 0)
    }

    /// The render follows "harmony pitch + (source − sung centre) × 0.7" over the flattened lead and
    /// is silent between its notes; when the engine cannot render, the notes sing on the "oo" choir.
    @Test func harmonyRenderFollowsTheLeadAndFallsBackToTheChoir() throws {
        var (project, id) = try Self.song()
        try HarmonyWriter.addLine(.thirdAbove, track: id, to: &project)
        let track = try Self.track(project, id)
        let line = try #require(track.harmonies?.first)
        let notes = project.voiceTakes![0].notes
        let rate = 48_000.0
        var samples = [Float](repeating: 0, count: Int(8 * rate))
        for note in notes {
            let hz = 440 * pow(2, (note.pitch - 69) / 12)
            for index in Int(note.onset * rate)..<Int(note.end * rate) { samples[index] = Float(0.3 * sin(2 * Double.pi * hz * Double(index) / rate)) }
        }
        let frames = VocalFixtures.frames(notes, seconds: 8) { note, t in note.pitch + 0.2 * sin(2 * Double.pi * 5 * t) }
        let audio = TakeFileReader.Audio(samples: samples, channels: 1, rate: rate)
        let job = try #require(HarmonyRenderPlan.job(line: line, track: track, project: project, frames: { _ in frames }, audio: { _ in audio }))
        #expect(job.startTick == 0 && job.source.count == Int(job.seconds * rate) && job.job.targetHz.count == Int(ceil(job.seconds * 100)))
        #expect(job.job.key == HarmonyRenderPlan.job(line: line, track: track, project: project, frames: { _ in frames }, audio: { _ in audio })?.job.key)
        for note in line.notes.prefix(6) {
            let k = Int((AudioTrackEditing.seconds(ticks: note.tick - job.startTick, bpm: project.bpm) + 0.15) * 100)
            let source = 69 + 12 * log2(Double(job.job.sourceHz[k]) / 440)
            let centre = try #require(notes.first { $0.id == note.source }).pitch
            let target = 69 + 12 * log2(Double(job.job.targetHz[k]) / 440)
            #expect(abs(target - (Double(note.pitch) + (source - centre) * 0.7)) < 0.001)
        }
        struct Echo: TuneRendering { func render(_ job: TuneRenderJob, source: [Float]) -> [Float]? { source } }
        let voiced = HarmonyRenderPlan.render(job, renderer: Echo())
        #expect(voiced.voice && voiced.samples.count == job.source.count)
        let gap = Int(1.55 * rate)   // between two notes, beyond the spread
        #expect(voiced.samples[gap] == 0 && voiced.samples[Int(0.3 * rate)] != 0)
        // Group T's engine sings the line in the voice; an engine that refuses falls back to the choir.
        let sung = HarmonyRenderPlan.render(job, renderer: KernelTuneRenderer())
        #expect(sung.voice && sung.samples.count == job.source.count && sung.samples[gap] == 0)
        struct Refuses: TuneRendering { func render(_ job: TuneRenderJob, source: [Float]) -> [Float]? { nil } }
        let choir = HarmonyRenderPlan.render(job, renderer: Refuses())
        #expect(!choir.voice && choir.samples.count == Int(job.seconds * rate))
        let loud = choir.samples[Int(0.2 * rate)..<Int(0.4 * rate)].map { abs($0) }.max() ?? 0
        #expect(loud > 0.05 && loud < 1 && choir.samples[Int(4.0 * rate)] == 0)
    }

    @Test func doublesAndHarmonyRendersAddClipsToTheLane() throws {
        var (project, id) = try Self.song()
        let classic = try GoldenSongs.handpan()
        #expect(VocalExtras.clips(project).isEmpty && VocalExtras.clips(classic).isEmpty, "nothing for songs without them")
        let settings = try #require(DoubleSettings.artificial(amount: 0.5))
        #expect(abs(settings.amount - 0.5) < 1e-9 && DoubleSettings.artificial(amount: 0) == nil)
        try settings.validate()
        project.audioTracks![0].double = settings
        let clips = VocalExtras.clips(project)
        #expect(clips.count == 2 && Set(clips.map(\.seed)).count == 2 && clips.allSatisfy { $0.kind == .artificialDouble && $0.adtCents == 11 && $0.lane == 0 })
        #expect(clips.map(\.pan) == [-(settings.width ?? 0), settings.width ?? 0] && VocalExtras.clips(project) == clips, "seeded: the same every time")
        try HarmonyWriter.addLine(.thirdAbove, track: id, to: &project)
        let line = try #require(project.audioTracks![0].harmonies?.first)
        let render = VocalExtras.HarmonyRender(takeID: UUID(), startTick: 480, seconds: 2)
        let withHarmony = VocalExtras.clips(project, harmonies: [line.id: render], range: barTicks..<(2 * barTicks))
        let harmony = try #require(withHarmony.first { $0.kind == .harmony })
        #expect(harmony.startTick == 0 && harmony.offset > 0 && harmony.pan == -0.35 && harmony.assetID == render.takeID)
        // A real double plays the other take where the comp plays the first.
        let take = project.audioAssets![0]
        let one = TakeRef(assetID: take.id, offset: 0, number: 1), two = TakeRef(assetID: take.id, offset: 4, number: 2)
        project.audioTracks![0].takeGroups = [TakeGroup(start: 0, length: 2 * barTicks, takes: [one, two], comp: [CompSegment(start: 0, end: barTicks, take: one.id)])]
        #expect(VocalExtras.canDoubleWithSecondTake(project.audioTracks![0]))
        project.audioTracks![0].double = DoubleSettings(mode: .real, take: two.id, width: 0.5, gainDB: -5)
        let real = VocalExtras.clips(project).filter { $0.kind == .realDouble }
        #expect(real.count == 1 && real[0].offset == 4 && real[0].pan == 0.5 && real[0].endTick == Double(barTicks))
        AudioTrackEditing.normalize(&project)
        try project.validate()
    }
}
