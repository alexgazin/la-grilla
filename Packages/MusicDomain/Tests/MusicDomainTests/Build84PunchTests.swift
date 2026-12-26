import Foundation
import Testing
@testable import MusicDomain

/// 84 · A punch-in goes into the group of takes it was sung over, wherever the recording began.
struct Build84PunchTests {
    private func song(_ group: TakeGroup, _ others: [TakeGroup] = []) throws -> Project {
        var project = Project(name: "Punch", bars: 8)
        project.bpm = 120
        let track = try AudioTrackEditing.addTrack(named: "Voice", kind: .vocal, to: &project)
        let files = Set(([group] + others).flatMap(\.takes).map(\.assetID))
        project.audioAssets = files.map { AudioAssetRecord(id: $0, sha256: String(repeating: "a", count: 64), byteCount: 4_096, sampleRate: 48_000, duration: 60, origin: .syntheticFixture) }
        let index = try #require(project.audioTracks?.firstIndex { $0.id == track })
        project.audioTracks![index].takeGroups = [group] + others
        AudioTrackEditing.normalize(&project)
        return project
    }
    private func group(_ bars: Range<Int>, takes: Int) -> TakeGroup {
        let refs = (1...takes).map { TakeRef(assetID: UUID(), offset: 0, number: $0) }
        return TakeGroup(start: bars.lowerBound * barTicks, length: bars.count * barTicks, takes: refs,
                         comp: [CompSegment(start: bars.lowerBound * barTicks, end: bars.upperBound * barTicks, take: refs.last!.id)])
    }
    /// At how many places of the bar (in the middle of each beat) more than one recording sounds.
    private func doubled(_ project: Project, bar: Int) -> Int {
        let clips = AudioTrackEditing.kernelClips(project)
        return (0..<4).filter { beat in
            let tick = Double(bar * barTicks + beat * ppq + ppq / 2)
            return clips.filter { $0.startTick <= tick && tick < $0.endTick }.count != 1
        }.count
    }
    private func punch(_ project: inout Project, _ range: Range<Int>, from start: Int) throws -> Int? {
        let pass = AudioAssetRecord(id: UUID(), sha256: String(repeating: "b", count: 64), byteCount: 4_096, sampleRate: 48_000, duration: 60, origin: .syntheticFixture)
        project.audioAssets!.append(pass)
        let number = AudioComp.joinPunch(pass.id, over: range, recordStart: start, skip: 0.02, track: &project.audioTracks![0], bpm: project.bpm)
        try project.validate()
        return number
    }

    /// The recording began a beat into bar 1 (the song had no time for the whole run-up), and four bars into a group of eight.
    @Test(arguments: [(2, 1, 0), (2, 1, 960), (8, 5, 4 * 3_840)])
    func aPunchJoinsTheTakesUnderIt(_ bars: Int, _ bar: Int, _ start: Int) throws {
        var project = try song(group(0..<bars, takes: 3))
        #expect(try punch(&project, bar * barTicks..<(bar + 1) * barTicks, from: start) == 4)
        let groups = try #require(project.audioTracks?[0].takeGroups)
        #expect(groups.count == 1 && groups[0].takes.count == 4 && groups[0].range == 0..<bars * barTicks)
        #expect((0..<bars).allSatisfy { doubled(project, bar: $0) == 0 })
        // The file is read where it was heard: the punch bar, seen from the tick it began at, after the latency.
        let clip = try #require(AudioTrackEditing.kernelClips(project).first { $0.startTick > Double(bar * barTicks) - 100 && $0.startTick < Double(bar * barTicks) + 100 })
        let there = 0.02 + (clip.startTick - Double(start)) / Double(ppq) * 0.5
        #expect(abs(clip.offset - there) < 1e-6)
    }

    @Test func aPunchPastTheEndOfTheTakesMakesTheGroupLonger() throws {
        var project = try song(group(2..<4, takes: 2))
        #expect(try punch(&project, 1 * barTicks..<3 * barTicks, from: 0) == 3)
        #expect(project.audioTracks?[0].takeGroups?.first?.range == barTicks..<4 * barTicks)
        #expect((1..<4).allSatisfy { doubled(project, bar: $0) == 0 })
        let old = try #require(project.audioTracks?[0].takeGroups?.first?.takes.first)
        #expect(abs(old.offset + 2) < 1e-9, "the older takes stay where they were heard")
    }

    @Test func aSecondGroupUnderThePunchIsSilentThere() throws {
        var project = try song(group(0..<2, takes: 1), [group(2..<4, takes: 1)])
        #expect(try punch(&project, 1 * barTicks..<3 * barTicks, from: 0) == 2)
        #expect((0..<4).allSatisfy { doubled(project, bar: $0) == 0 })
    }

    @Test func aFullGroupKeepsTheTakesThatAreHeard() throws {
        var project = try song(group(0..<2, takes: TakeGroup.maximumTakes))
        let first = project.audioTracks![0].takeGroups![0].takes[0].id
        project.audioTracks![0].takeGroups![0].comp = [CompSegment(start: 0, end: 2 * barTicks, take: first)]
        #expect(try punch(&project, barTicks..<2 * barTicks, from: 0) == TakeGroup.maximumTakes + 1)
        let group = try #require(project.audioTracks?[0].takeGroups?.first)
        #expect(group.takes.count == TakeGroup.maximumTakes && group.takes.contains { $0.id == first })
    }

    @Test func aPunchBesideTheTakesIsNoneOfThem() throws {
        var project = try song(group(0..<2, takes: 1))
        #expect(try punch(&project, 2 * barTicks..<3 * barTicks, from: barTicks) == nil)
    }

    /// A double that plays a pass from before its first tick made the kernel refuse every recorded track.
    @Test func theDoublesOfALatePassBeginWithIt() throws {
        for real in [true, false] {
            var project = try song(group(0..<8, takes: 1))
            _ = try punch(&project, 5 * barTicks..<6 * barTicks, from: 4 * barTicks)
            let pass = project.audioTracks![0].takeGroups![0].takes[1].id
            if !real { project.audioTracks![0].takeGroups![0].comp = [CompSegment(start: 0, end: 8 * barTicks, take: pass)] }
            project.audioTracks![0].double = real ? DoubleSettings(mode: .real, take: pass) : DoubleSettings(mode: .artificial)
            AudioTrackEditing.normalize(&project)
            try project.validate()
            let clips = VocalExtras.clips(project)
            #expect(!clips.isEmpty && clips.allSatisfy { $0.offset >= 0 && $0.endTick > $0.startTick && $0.startTick >= Double(4 * barTicks) - 40 }, "real \(real): \(clips.map(\.startTick))")
            #expect(clips.allSatisfy { abs($0.offset - (0.02 + ($0.startTick - Double(4 * barTicks)) / Double(ppq) * 0.5)) < 0.001 })
        }
    }

    @Test func aFullGroupKeepsTheTakeOfTheDouble() throws {
        var project = try song(group(0..<2, takes: TakeGroup.maximumTakes))
        let first = project.audioTracks![0].takeGroups![0].takes[0].id
        project.audioTracks![0].double = DoubleSettings(mode: .real, take: first)
        AudioTrackEditing.normalize(&project)
        _ = try punch(&project, barTicks..<2 * barTicks, from: 0)
        #expect(project.audioTracks![0].takeGroups![0].takes.contains { $0.id == first })
        let file = project.audioAssets![0].id
        #expect(AudioComp.joinLoop(file, passes: [0, 4, 8], over: 0..<2 * barTicks, track: &project.audioTracks![0], bpm: 120) == 3)
        try project.validate()
        #expect(project.audioTracks![0].takeGroups![0].takes.contains { $0.id == first } && project.audioTracks![0].takeGroups![0].takes.count == TakeGroup.maximumTakes)
    }

    /// Loop takes over bars 1–4, then over 1–8; and over 3–4, a punch into 2–3, over 3–4 again.
    @Test func loopTakesOverOtherBarsAreHeardAlone() throws {
        var project = try song(group(0..<4, takes: 2))
        let file = project.audioAssets![0].id
        #expect(AudioComp.joinLoop(file, passes: [0, 16], over: 0..<8 * barTicks, track: &project.audioTracks![0], bpm: 120) == 2)
        try project.validate()
        #expect(project.audioTracks![0].takeGroups!.count == 2 && (0..<8).allSatisfy { doubled(project, bar: $0) == 0 })
        project = try song(group(2..<4, takes: 1))
        _ = try punch(&project, barTicks..<3 * barTicks, from: 0)
        #expect(AudioComp.joinLoop(project.audioAssets![0].id, passes: [0], over: 2 * barTicks..<4 * barTicks, track: &project.audioTracks![0], bpm: 120) == 1)
        try project.validate()
        #expect((1..<4).allSatisfy { doubled(project, bar: $0) == 0 })
    }

    /// A take that was there before stays as take 1, and what lies beside the bars stays where it was.
    @Test func loopTakesOverAClipKeepIt() throws {
        var project = try song(group(0..<1, takes: 1))
        let file = project.audioAssets![0].id
        project.audioTracks![0].takeGroups = nil
        project.audioTracks![0].clips = [AudioClip(assetID: file, start: 0, offset: 1, duration: 16)]
        #expect(AudioComp.joinLoop(file, passes: [0, 4], over: 2 * barTicks..<4 * barTicks, track: &project.audioTracks![0], bpm: 120) == 2)
        AudioTrackEditing.normalize(&project)
        try project.validate()
        let group = try #require(project.audioTracks![0].takeGroups?.first)
        #expect(group.takes.map(\.number) == [1, 2, 3] && abs(group.takes[0].offset - 5) < 1e-9 && group.comp.map(\.take) == [group.takes[2].id])
        #expect(project.audioTracks![0].clips.map(\.start) == [0, 4 * barTicks] && (0..<8).allSatisfy { doubled(project, bar: $0) == 0 })
    }

    @Test func aPhraseChosenInOneGroupIsHeardAlone() throws {
        var project = try song(group(0..<2, takes: 1), [group(2..<4, takes: 1)])
        _ = try punch(&project, 1 * barTicks..<3 * barTicks, from: 0)
        let second = project.audioTracks![0].takeGroups![1]
        project.audioTracks![0].takeGroups![1].comp = AudioComp.assign(second.comp, range: 2 * barTicks..<3 * barTicks, take: second.takes[0].id)
        AudioComp.hush(&project.audioTracks![0], except: second.id, over: 2 * barTicks..<3 * barTicks)
        try project.validate()
        #expect((0..<4).allSatisfy { doubled(project, bar: $0) == 0 })
    }

    /// "A · Dry" of a plain recorded track is the first to have a chain: refused until the song carries the newer format's number.
    @Test func theDrySideOfAPlainTrackIsAccepted() throws {
        var project = Project(name: "Plain", bars: 4)
        _ = try AudioTrackEditing.addTrack(named: "Audio 1", to: &project)
        try project.validate()
        var chain = AudioInsertChain(); chain.bypass = true
        project.audioTracks![0].inserts = chain
        #expect(throws: MusicError.unsupportedSchema) { try project.validate() }
        project.normalizeSchema()
        try project.validate()
    }

    /// A recording ends its latency before the bar line; it, short ones and one beside a group stay as takes. The probe lost them.
    @Test func whatLayUnderNewTakesStaysAsATake() throws {
        func plain(_ clips: [AudioClip], groups: [TakeGroup]? = nil) throws -> Project {
            var project = try song(group(0..<1, takes: 1))
            project.audioTracks![0].takeGroups = groups
            project.audioTracks![0].clips = clips.map { var clip = $0; clip.assetID = project.audioAssets![0].id; return clip }
            return project
        }
        let some = UUID(), new = UUID()
        for clips in [[AudioClip(assetID: some, start: 0, offset: 0.02, duration: 7.98)], [AudioClip(assetID: some, start: barTicks, offset: 0, duration: 1), AudioClip(assetID: some, start: 2 * barTicks, offset: 5, duration: 2)]] {
            var project = try plain(clips)
            let old = project.audioTracks![0].clips
            #expect(AudioComp.joinLoop(new, passes: [0.02, 8.02], over: 0..<4 * barTicks, track: &project.audioTracks![0], bpm: 120) == 2)
            let group = project.audioTracks![0].takeGroups![0]
            #expect(group.takes.count == old.count + 2 && group.takes.map(\.number) == Array(1...old.count + 2) && project.audioTracks![0].clips.isEmpty)
            #expect(group.comp.map(\.take) == [group.takes.last!.id])
            for (take, clip) in zip(group.takes, old) { #expect(abs(take.offset - (clip.offset - Double(clip.start) / Double(ppq) * 0.5)) < 1e-6) }
            // The same bars again: the group gets two more and nothing twice.
            #expect(AudioComp.joinLoop(new, passes: [16.02, 24.02], over: 0..<4 * barTicks, track: &project.audioTracks![0], bpm: 120) == 2)
            #expect(project.audioTracks![0].takeGroups![0].takes.count == old.count + 4)
        }
        // A punch into the last bar of a recording that ends 20 ms early.
        var project = try plain([AudioClip(assetID: some, start: 0, offset: 0.02, duration: 7.98)])
        #expect(AudioComp.newPunch(new, over: 3 * barTicks..<4 * barTicks, recordStart: 2 * barTicks, skip: 0.02, track: &project.audioTracks![0], bpm: 120) == 2)
        #expect(project.audioTracks![0].takeGroups![0].takes.map { ($0.offset * 1000).rounded() } == [6020, 2020])
        // A punch stopped at once keeps what lay there too; the double takes a whole pass, not the short clip under it.
        project = try plain([AudioClip(assetID: some, start: 0, offset: 0, duration: 8)])
        #expect(AudioComp.newPunch(new, over: barTicks..<barTicks + 200, recordStart: 0, skip: 0, track: &project.audioTracks![0], bpm: 120) == 2)
        project = try plain([AudioClip(assetID: some, start: barTicks, offset: 0, duration: 1)])
        #expect(AudioComp.joinLoop(new, passes: [0, 8], over: 0..<4 * barTicks, track: &project.audioTracks![0], bpm: 120) == 2)
        #expect(AudioComp.secondTake(project.audioTracks![0]) == project.audioTracks![0].takeGroups![0].takes[1].id)
        // A clip that only reaches 100 ms into the bars goes on beside them and is no take.
        project = try plain([AudioClip(assetID: some, start: 0, offset: 0, duration: 4.1)])
        #expect(AudioComp.joinLoop(new, passes: [0], over: 2 * barTicks..<4 * barTicks, track: &project.audioTracks![0], bpm: 120) == 1)
        #expect(project.audioTracks![0].takeGroups![0].takes.count == 1 && project.audioTracks![0].clips.count == 1)
    }

    @Test func theDoubleIsATakeOfTheGroupThatIsHeard() throws {
        var project = try song(group(0..<4, takes: 2))
        #expect(AudioComp.joinLoop(project.audioAssets![0].id, passes: [0, 16], over: 0..<8 * barTicks, track: &project.audioTracks![0], bpm: 120) == 2)
        let groups = project.audioTracks![0].takeGroups!
        #expect(AudioComp.secondTake(project.audioTracks![0]) == groups[1].takes[0].id)
        project.audioTracks![0].double = DoubleSettings(mode: .real, take: AudioComp.secondTake(project.audioTracks![0]))
        AudioTrackEditing.normalize(&project)
        try project.validate()
        #expect(!VocalExtras.clips(project).isEmpty)
    }
}
