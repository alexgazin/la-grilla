import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 61 · Group U: AUv3 instruments live (BUILD61_ARCHITECT §A3.1, §A3.3–A3.6). The domain half: putting a plug-in on a
/// track (at most 4), its settings, "Keep the plugin's sound in the song" (the stamp, current or out of date), what plays
/// where the plug-in is not live (the frozen sound on its own lane, else the built-in stand-in), the notices' list, the
/// latency line, the slot health that decides the in-app call check (fallback F1), crashes and overload, slot
/// assignment, and the export's plug-in path (`OfflineRenderer.render(…, hosted:)`). The units themselves are app code;
/// `Tools/AUHostCheck` drives Apple's instruments through the same render function on macOS CI.
struct PluginInstrumentTests {
    static func sampler(state: Data? = nil) -> PluginReference {
        PluginReference(kind: .instrument, type: PluginReference.fourCC("aumu"), subtype: PluginReference.fourCC("samp"),
                        manufacturer: PluginReference.fourCC("appl"), name: "AUSampler", maker: "Apple", state: state)
    }
    static func dls() -> PluginReference {
        PluginReference(kind: .instrument, type: PluginReference.fourCC("aumu"), subtype: PluginReference.fourCC("dls "),
                        manufacturer: PluginReference.fourCC("appl"), name: "DLSMusicDevice", maker: "Apple")
    }
    /// A frozen recording (a 54-style mono Float32 take) of `seconds`.
    static func record(seconds: Double = 2) -> AudioAssetRecord {
        let frames = Int(seconds * 48_000)
        return AudioAssetRecord(sha256: String(repeating: "c", count: 64), byteCount: frames * 4 + 4_096, sampleRate: 48_000, duration: seconds, origin: .plugin)
    }
    static func song() -> Project { Project.demo() }
    static var bass: Int { 2 }

    // MARK: Editing

    @Test func aPluginGoesOnATrackAndComesOff() throws {
        var project = Self.song()
        let bass = project.tracks[Self.bass].id
        let studio = project.tracks[Self.bass].studioSound, palette = project.tracks[Self.bass].presetVersion
        try PluginInstrumentEditing.assign(Self.sampler(), to: bass, in: &project)
        #expect(project.tracks[Self.bass].instrumentPlugin?.name == "AUSampler" && project.schemaVersion == 18)
        #expect(project.tracks[Self.bass].studioSound == studio && project.tracks[Self.bass].presetVersion == palette, "the built-in sound stays the stand-in")
        try project.validate()
        let first = project.tracks[Self.bass].instrumentPlugin!.id
        try PluginInstrumentEditing.assign(Self.sampler(state: Data([1, 2, 3])), to: bass, in: &project)
        #expect(project.tracks[Self.bass].instrumentPlugin?.id == first, "the same unit keeps its id")
        try PluginInstrumentEditing.assign(Self.dls(), to: bass, in: &project)
        #expect(project.tracks[Self.bass].instrumentPlugin?.id != first && project.hostedTrackIndices == [Self.bass])
        PluginInstrumentEditing.remove(from: bass, in: &project)
        #expect(project.tracks[Self.bass].instrumentPlugin == nil && project.schemaVersion == 15)
        try project.validate()
    }

    @Test func atMostFourTracksPlayPlugins() throws {
        var project = Self.song()
        for _ in 0..<3 { try project.addMelody() }
        for track in project.tracks.dropFirst(2) { try PluginInstrumentEditing.assign(Self.sampler(), to: track.id, in: &project) }
        #expect(project.hostedTrackIndices.count == 4)
        try project.addMelody()
        #expect(throws: PluginInstrumentError.tooManyTracks) { try PluginInstrumentEditing.assign(Self.sampler(), to: project.tracks.last!.id, in: &project) }
        // Replacing the plug-in of a track that has one is not a fifth.
        try PluginInstrumentEditing.assign(Self.dls(), to: project.tracks[2].id, in: &project)
        try project.validate()
        var effect = Self.sampler(); effect.kind = .effect
        #expect(throws: PluginInstrumentError.notAnInstrument) { try PluginInstrumentEditing.assign(effect, to: project.tracks[2].id, in: &project) }
        #expect(PluginInstrumentError.tooManyTracks.errorDescription?.contains("4") == true)
        #expect(PluginInstrumentEditing.recommendedTracks(machine: "iPhone12,8") == 2 && PluginInstrumentEditing.recommendedTracks(machine: "iPhone12,1") == 2)
        #expect(PluginInstrumentEditing.recommendedTracks(machine: "iPhone17,1") == 4)
    }

    @Test func settingsOverTwoMegabytesStayInTheSession() throws {
        var project = Self.song()
        let bass = project.tracks[Self.bass].id
        try PluginInstrumentEditing.assign(Self.sampler(), to: bass, in: &project)
        try PluginInstrumentEditing.setState(Data(repeating: 7, count: 1_000), of: bass, in: &project)
        #expect(project.tracks[Self.bass].instrumentPlugin?.state?.count == 1_000)
        #expect(throws: PluginInstrumentError.stateTooLarge) {
            try PluginInstrumentEditing.setState(Data(repeating: 7, count: PluginReference.maximumState + 1), of: bass, in: &project)
        }
        #expect(project.tracks[Self.bass].instrumentPlugin?.state?.count == 1_000, "the song keeps the last settings that fit")
    }

    @Test func componentKeysAndTitles() {
        #expect(Self.sampler().componentKey == "aumu-samp-appl" && Self.dls().componentKey == "aumu-dls-appl")
        #expect(Self.sampler().title == "AUSampler · Apple")
        let id = UUID()
        #expect(PluginInstrumentEditing.kernelIdentity(of: id) == TrackFeel.identity(of: id) && PluginInstrumentEditing.kernelIdentity(of: id) != 0)
    }

    // MARK: Freeze

    @Test func theFreezeStampFollowsTheNotesAndTheSettings() throws {
        var project = Self.song()
        let bass = project.tracks[Self.bass].id
        #expect(PluginInstrumentEditing.stamp(project, track: bass) == nil, "no plug-in, no stamp")
        try PluginInstrumentEditing.assign(Self.sampler(), to: bass, in: &project)
        let stamp = try #require(PluginInstrumentEditing.stamp(project, track: bass))
        #expect(stamp.hasPrefix("v1-") && stamp.count <= 128 && PluginInstrumentEditing.stamp(project, track: bass) == stamp)
        #expect(!PluginInstrumentEditing.freezeNotes(project, track: bass).isEmpty)
        #expect(PluginInstrumentEditing.freezeState(project, track: bass) == .none)
        try PluginInstrumentEditing.freeze(Self.record(), track: bass, stamp: stamp, in: &project)
        #expect(PluginInstrumentEditing.freezeState(project, track: bass) == .current)
        try project.validate()
        var edited = project
        edited.bpm = 100
        #expect(PluginInstrumentEditing.freezeState(edited, track: bass) == .stale, "a tempo change makes it out of date")
        var tweaked = project
        try PluginInstrumentEditing.setState(Data([9]), of: bass, in: &tweaked)
        #expect(PluginInstrumentEditing.freezeState(tweaked, track: bass) == .stale, "new settings make it out of date")
        var otherTrack = project
        otherTrack.tracks[0].gain = -12
        #expect(PluginInstrumentEditing.freezeState(otherTrack, track: bass) == .current, "another track's mix does not")
    }

    @Test func drumHitsFreezeAsTheirGeneralMIDINotes() throws {
        let project = Self.song()
        let notes = PluginInstrumentEditing.freezeNotes(project, track: project.tracks[1].id)
        #expect(!notes.isEmpty && Set(notes.map(\.pitch)).isSubset(of: Set(Compiler.drumMap)) && notes.contains { $0.pitch == 36 })
        #expect(notes.allSatisfy { $0.end > $0.start && (1...127).contains($0.velocity) })
        #expect(PluginInstrumentEditing.freezeSeconds(project) > AudioTrackEditing.seconds(ticks: project.length, bpm: project.bpm))
    }

    @Test func aNewFreezeReplacesTheOldRecordingAndRemovingThePluginDropsIt() throws {
        var project = Self.song()
        let bass = project.tracks[Self.bass].id
        try PluginInstrumentEditing.assign(Self.sampler(), to: bass, in: &project)
        let stamp = PluginInstrumentEditing.stamp(project, track: bass)!
        let first = Self.record(), second = Self.record(seconds: 3)
        try PluginInstrumentEditing.freeze(first, track: bass, stamp: stamp, in: &project)
        try PluginInstrumentEditing.freeze(second, track: bass, stamp: stamp, in: &project)
        #expect(project.audioAssets?.map(\.id) == [second.id] && PluginInstrumentEditing.frozenAssets(project) == [second.id])
        AudioTrackEditing.removeUnusedTakes(&project)
        #expect(project.audioAssets?.map(\.id) == [second.id], "cleaning up takes keeps the frozen sound")
        var microphone = Self.record(); microphone.origin = .microphone
        #expect(throws: MusicError.self) { try PluginInstrumentEditing.freeze(microphone, track: bass, stamp: stamp, in: &project) }
        PluginInstrumentEditing.unfreeze(track: bass, in: &project)
        #expect(project.audioAssets == nil && project.tracks[Self.bass].pluginFreeze == nil && project.tracks[Self.bass].instrumentPlugin != nil)
        try PluginInstrumentEditing.freeze(first, track: bass, stamp: stamp, in: &project)
        PluginInstrumentEditing.remove(from: bass, in: &project)
        #expect(project.audioAssets == nil && project.tracks[Self.bass].pluginFreeze == nil && project.schemaVersion == 15)
    }

    // MARK: Playback where the plug-in is not live

    static func frozenSong() throws -> (Project, UUID, AudioAssetRecord) {
        var project = Self.song()
        let bass = project.tracks[Self.bass].id
        try PluginInstrumentEditing.assign(Self.sampler(), to: bass, in: &project)
        let record = Self.record(seconds: 4)
        try PluginInstrumentEditing.freeze(record, track: bass, stamp: PluginInstrumentEditing.stamp(project, track: bass)!, in: &project)
        return (project, bass, record)
    }

    @Test func aClassicSongPlaysUnchanged() throws {
        for project in try Build61ContractTests.songsBefore61() {
            #expect(PluginInstrumentEditing.playback(project, live: [], hasRecording: { _ in true }) == project)
        }
    }

    @Test func theFrozenSoundPlaysWhereThePluginIsNotLive() throws {
        var (project, bass, record) = try Self.frozenSong()
        project.tracks[Self.bass].gain = -9; project.tracks[Self.bass].pan = 0.25
        #expect(PluginInstrumentEditing.playback(project, live: [bass], hasRecording: { _ in true }) == project, "a live plug-in plays itself")
        let played = PluginInstrumentEditing.playback(project, live: [], hasRecording: { $0 == record.id })
        let lane = try #require(played.audioTracks?.last)
        #expect(lane.id == PluginInstrumentEditing.frozenLaneID(for: bass) && lane.id != bass)
        #expect(lane.clips.count == 1 && lane.clips[0].assetID == record.id && lane.clips[0].start == 0 && lane.gain == -9 && lane.pan == 0.25)
        #expect(played.tracks[Self.bass].mute && !project.tracks[Self.bass].mute, "the MIDI track is silent on the copy only")
        try played.validate()
        #expect(PluginInstrumentEditing.playback(project, live: [], hasRecording: { _ in false }) == project, "no recording loaded: the stand-in")
        var stale = project
        stale.bpm = 90
        #expect(PluginInstrumentEditing.playback(stale, live: [], hasRecording: { _ in true }) == stale, "out of date: the stand-in")
    }

    @Test func missingPluginsAreListedWithWhatTheyPlay() throws {
        var (project, bass, record) = try Self.frozenSong()
        try project.addMelody()
        let melody = project.tracks.last!.id
        try PluginInstrumentEditing.assign(Self.dls(), to: melody, in: &project)
        let absent = PluginInstrumentEditing.absent(project, installed: ["aumu-samp-appl"], hasRecording: { $0 == record.id })
        #expect(absent.map(\.trackID) == [melody] && absent[0].frozen == false && absent[0].plugin.name == "DLSMusicDevice")
        let both = PluginInstrumentEditing.absent(project, installed: [], hasRecording: { $0 == record.id })
        #expect(both.map(\.trackID) == [bass, melody] && both[0].frozen && !both[1].frozen)
    }

    // MARK: Latency

    @Test func theLatencyLine() {
        #expect(abs(PluginLatency.pluginMilliseconds(latencyFrames: 128, sampleRate: 48_000) - 5.333) < 0.01)
        #expect(PluginLatency.pluginMilliseconds(latencyFrames: 0, sampleRate: 48_000) > 2.6)
        #expect(PluginLatency(pluginMilliseconds: 5.3, deviceMilliseconds: 10.7).verdict == .good)
        #expect(PluginLatency(pluginMilliseconds: 15, deviceMilliseconds: 10.7).verdict == .noticeable)
        #expect(PluginLatency(pluginMilliseconds: 42, deviceMilliseconds: 10.7).verdict == .hard)
        #expect(PluginLatency(pluginMilliseconds: 5, deviceMilliseconds: 1, measuredMilliseconds: .nan).measuredMilliseconds == nil)
        #expect(PluginLatency.text(5.333, locale: Locale(identifier: "en_US")) == "5.3" && PluginLatency.text(5.333, locale: Locale(identifier: "ru_RU")) == "5,3")
        #expect(PluginLatency.text(42.4, locale: Locale(identifier: "en_US")) == "42" && PluginLatency.text(16, locale: Locale(identifier: "en_US")) == "16")
    }

    // MARK: Slot health

    static func histogram(_ microseconds: Double, count: UInt64) -> [UInt64] {
        var buckets = [UInt64](repeating: 0, count: HostedSlotHealth.buckets)
        buckets[HostedSlotHealth.bucket(microseconds: microseconds)] = count
        return buckets
    }

    @Test func theCallCheckPassesOrSwitchesToTheEngineMix() {
        var fast = HostedSlotHealth()
        #expect(fast.update(.init(time: 0, calls: 30, histogram: Self.histogram(40, count: 30))) == .checking)
        #expect(fast.update(.init(time: 0.25, calls: 100, histogram: Self.histogram(40, count: 100))) == .checking, "the warm-up ends: the check starts")
        #expect(fast.update(.init(time: 1, calls: 400, histogram: Self.histogram(40, count: 400))) == .checking)
        #expect(fast.update(.init(time: 1.5, calls: 500, histogram: Self.histogram(40, count: 500))) == .healthy && !fast.checking)
        // A slow start (warming up out of process) does not count; slow calls after it do.
        var cold = HostedSlotHealth()
        #expect(cold.update(.init(time: 0.25, calls: 64, histogram: Self.histogram(900, count: 64))) == .checking)
        var warm = Self.histogram(40, count: 400); warm[HostedSlotHealth.bucket(microseconds: 900)] = 64
        #expect(cold.update(.init(time: 1.5, calls: 464, histogram: warm)) == .healthy, "the warm-up's slow calls are left out")
        var slow = HostedSlotHealth()
        #expect(slow.update(.init(time: 0.25, calls: 64, histogram: Self.histogram(40, count: 64))) == .checking)
        var buckets = Self.histogram(40, count: 424); buckets[HostedSlotHealth.bucket(microseconds: 900)] = 20
        #expect(slow.update(.init(time: 1.5, calls: 444, histogram: buckets)) == .switchToEngineMix, "p99 over 0.5 ms")
        var failing = HostedSlotHealth()
        #expect(failing.update(.init(time: 0.25, calls: 64, histogram: Self.histogram(40, count: 64))) == .checking)
        #expect(failing.update(.init(time: 1.5, calls: 444, failures: 3, histogram: Self.histogram(40, count: 444))) == .switchToEngineMix)
        var engine = HostedSlotHealth(checking: false)
        #expect(engine.update(.init(time: 0, calls: 0)) == .healthy)
        #expect(HostedSlotHealth.percentile([], 0.99) == nil && HostedSlotHealth.percentile(Self.histogram(40, count: 10), 0.99) == 50)
    }

    @Test func aCrashSilencesTheSlot() {
        var health = HostedSlotHealth(checking: false)
        #expect(health.update(.init(time: 0, calls: 10)) == .healthy)
        #expect(health.update(.init(time: 0.25, calls: 20, failures: 5, consecutiveFailures: 5)) == .healthy, "a few failures are not a crash")
        #expect(health.update(.init(time: 0.5, calls: 60, failures: 40, consecutiveFailures: 40)) == .crashed)
        var gone = HostedSlotHealth()
        #expect(gone.update(.init(time: 0, calls: 1, failures: 1, consecutiveFailures: 1, lastStatus: HostedSlotHealth.instanceInvalidated)) == .crashed)
    }

    @Test func overloadPausesTheSlotAfterTwoSeconds() {
        var health = HostedSlotHealth(checking: false)
        var verdicts: [HostedSlotHealth.Verdict] = []
        for step in 0...10 {
            let time = Double(step) * 0.25
            verdicts.append(health.update(.init(time: time, calls: UInt64(step) * 100, slowCalls: UInt64(step) * 80)))
        }
        #expect(verdicts.contains(.overloaded) && verdicts.prefix(8).allSatisfy { $0 == .healthy })
        var overflowing = HostedSlotHealth(checking: false)
        var results: [HostedSlotHealth.Verdict] = []
        for step in 0...10 { results.append(overflowing.update(.init(time: Double(step) * 0.25, calls: UInt64(step) * 100, overflows: step))) }
        #expect(results.contains(.overloaded))
        var calm = HostedSlotHealth(checking: false)
        var quiet: [HostedSlotHealth.Verdict] = []
        for step in 0...10 { quiet.append(calm.update(.init(time: Double(step) * 0.25, calls: UInt64(step) * 100, slowCalls: UInt64(step) * 10, overflows: step / 3))) }
        #expect(!quiet.contains(.overloaded), "occasional slow calls and overflows are fine")
    }

    @Test func slotsStayWithTheirTracks() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()
        let first = HostedSlotPlan.assign([a, b], keeping: [:])
        #expect(first == [a: 0, b: 1])
        let second = HostedSlotPlan.assign([b, c, d, e], keeping: first)
        #expect(second[b] == 1 && Set(second.values) == [0, 1, 2, 3] && second.count == 4)
        #expect(HostedSlotPlan.assign([c], keeping: [c: 9]) == [c: 0])
    }

    // MARK: Export

    final class FakeRenderer: HostedInstrumentRendering, @unchecked Sendable {
        let lock = NSLock()
        var asked = 0, attached: [Project] = [], detached = 0
        let plays: Set<UUID>
        init(plays: Set<UUID>) { self.plays = plays }
        func playable(_ project: Project) async -> Set<UUID> { lock.withLock { asked += 1 }; return plays }
        func attach(_ project: Project, kernel: OpaquePointer, sampleRate: Double) async throws -> [String] {
            lock.withLock { attached.append(project) }
            return ["AUSampler · Apple"]
        }
        func detach(kernel: OpaquePointer) { lock.lock(); detached += 1; lock.unlock() }
    }

    static func render(_ project: Project, takes: AudioTakeLibrary = AudioTakeLibrary(), isolated: UUID? = nil,
                       hosted: (any HostedInstrumentRendering)? = nil) async throws -> (Data, RenderReceipt) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("plugin-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let receipt = try await OfflineRenderer.render(project, to: url, settings: WAVSettings(sampleRate: 48_000, bitDepth: 16, tailSeconds: 0, dither: false),
                                                       range: 0..<barTicks, isolatedTrack: isolated, takes: takes, hosted: hosted)
        return (try Data(contentsOf: url), receipt)
    }

    @Test func aClassicSongNeverAsksTheRenderer() async throws {
        let project = Self.song()
        let fake = FakeRenderer(plays: [])
        let (plain, receipt) = try await Self.render(project)
        let (asked, askedReceipt) = try await Self.render(project, hosted: fake)
        #expect(plain == asked && fake.asked == 0 && fake.attached.isEmpty && receipt.plugins.isEmpty && askedReceipt.plugins.isEmpty)
    }

    @Test func aPluginTrackWithoutItsPluginPlaysItsBuiltInSound() async throws {
        let classic = Self.song()
        var project = classic
        try PluginInstrumentEditing.assign(Self.sampler(), to: project.tracks[Self.bass].id, in: &project)
        let (built, _) = try await Self.render(classic)
        let (standIn, receipt) = try await Self.render(project)
        #expect(standIn == built && receipt.plugins.isEmpty, "no renderer and no frozen sound: the stand-in, exactly the built-in sound")
    }

    @Test func theExportAttachesThePluginsItCanPlay() async throws {
        var project = Self.song()
        let bass = project.tracks[Self.bass].id
        try PluginInstrumentEditing.assign(Self.sampler(), to: bass, in: &project)
        let fake = FakeRenderer(plays: [bass])
        let (_, receipt) = try await Self.render(project, hosted: fake)
        #expect(fake.asked == 1 && fake.attached.count == 1 && fake.detached == 1 && receipt.plugins == ["AUSampler · Apple"])
        #expect(fake.attached.first?.tracks[Self.bass].instrumentPlugin != nil)
        let none = FakeRenderer(plays: [])
        let (_, nothing) = try await Self.render(project, hosted: none)
        #expect(none.asked == 1 && none.attached.isEmpty && none.detached == 0 && nothing.plugins.isEmpty, "nothing to play: no slot is attached")
    }

    @Test func theExportPlaysTheFrozenSoundWhereThePluginIsMissing() async throws {
        let (project, bass, record) = try Self.frozenSong()
        var takes = AudioTakeLibrary()
        let frames = Int(record.duration * 48_000)
        takes.insert(record.id, samples: (0..<frames).map { index in Float(sin(Double(index) * 2 * .pi * 110 / 48_000) * 0.5) }, rate: 48_000)
        let (standIn, _) = try await Self.render(project)
        let (frozen, receipt) = try await Self.render(project, takes: takes)
        #expect(frozen != standIn && receipt.plugins.isEmpty, "the frozen recording plays instead of the stand-in")
        let (alone, _) = try await Self.render(project, takes: takes, isolated: bass)
        #expect(alone.count > 44 && alone.dropFirst(44).contains { $0 != 0 }, "the track's stem is its frozen sound")
        let live = FakeRenderer(plays: [bass])
        let (_, playedLive) = try await Self.render(project, takes: takes, hosted: live)
        #expect(playedLive.plugins == ["AUSampler · Apple"] && live.attached.first?.audioTracks == nil, "a live plug-in plays instead of its frozen sound")
    }
}
