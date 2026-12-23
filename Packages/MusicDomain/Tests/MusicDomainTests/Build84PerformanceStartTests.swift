import AudioDSP
import Foundation
import Testing
@testable import MusicDomain

/// 84 · A performance starts at every tempo and from every part.
///
/// The kernel refused a recording longer than 384 s (the 64-bar song of build 38 at 40 BPM) without a word. The app asks for room for
/// the longest song, 256 bars since build 61: at 120 BPM that is 512 s, so Record never started under 160 BPM. The iPhone tests that
/// record a performance found it; nothing here started one the way the app does.
struct Build84PerformanceStartTests {
    /// The limit `AudioController.beginPerformance` asks for.
    private func limit(_ bpm: Double, rate: Double) -> UInt64 { UInt64((Double(songTickLimit) / Double(ppq) * 60 / bpm * rate).rounded()) }

    private func kernel(bpm: Double, rate: Double, bars: Int = 4) throws -> OpaquePointer {
        let kernel = try #require(lg_create(rate))
        var note = LGNote(tick: 0, duration: 3840, pitch: 60, velocity: 100, track: 0, pad: -1, instrument: 0)
        #expect(lg_submit(kernel, &note, 1, bpm, 0, Int32(bars * barTicks), 1, 1) != 0)
        return kernel
    }

    private func render(_ kernel: OpaquePointer, frames: Int) {
        var left = [Float](repeating: 0, count: 512), right = left, remaining = frames
        while remaining > 0 { let count = min(remaining, 512); lg_render(kernel, &left, &right, Int32(count)); remaining -= count }
    }

    @Test(arguments: [40.0, 60, 72, 90, 120, 128, 159, 160, 200, 240], [44_100.0, 48_000, 96_000])
    func recordingStartsAtEveryTempo(bpm: Double, rate: Double) throws {
        let kernel = try kernel(bpm: bpm, rate: rate)
        defer { lg_destroy(kernel) }
        render(kernel, frames: 512)
        lg_seek(kernel, 0)
        #expect(lg_perform_begin(kernel, 1, 7, 1, limit(bpm, rate: rate)) == 1, "\(bpm) BPM at \(rate) Hz")
        render(kernel, frames: 512)
        #expect(lg_perform_epoch(kernel) == 7, "\(bpm) BPM at \(rate) Hz: the player waits for this")
        #expect(lg_perform_recording(kernel) == 1 && lg_perform_mode(kernel) == 1)
        lg_perform_record_stop(kernel)
        render(kernel, frames: 1024)
        #expect(lg_perform_recording(kernel) == 0 && lg_perform_duration(kernel) > 0)
    }

    /// Songs have up to 16 parts since build 51; the start knew eight.
    @Test func aPerformanceStartsFromEveryPart() throws {
        let kernel = try kernel(bpm: 100, rate: 48_000, bars: 16)
        defer { lg_destroy(kernel) }
        for part in 1...maximumSections {
            #expect(lg_perform_begin(kernel, Int32(part), Int32(part), 0, 0) == 1, "part \(part)")
            render(kernel, frames: 512)
            #expect(Int(lg_perform_epoch(kernel)) == part && Int(lg_perform_active_token(kernel)) == part)
        }
        #expect(lg_perform_begin(kernel, 0, 40, 0, 0) == 0 && lg_perform_begin(kernel, Int32(maximumSections + 1), 40, 0, 0) == 0)
        #expect(lg_perform_begin(kernel, 1, 0, 0, 0) == 0 && lg_perform_begin(kernel, 1, 41, 1, 0) == 0)
        #expect(lg_perform_begin(kernel, 1, 42, 1, limit(40, rate: 48_000) * 2) == 0, "Longer than any song")
        render(kernel, frames: 512)
        #expect(Int(lg_perform_epoch(kernel)) == maximumSections, "A refused start changes nothing")
    }

    /// A take of the whole length plays back and exports: the replay had the same 384 s.
    @Test func aLongTakeIsAcceptedForReplay() throws {
        let kernel = try kernel(bpm: 40, rate: 48_000)
        defer { lg_destroy(kernel) }
        var first = LGPerformanceEvent()
        first.kind = 1; first.token = 1; first.a = 0; first.b = Int32(4 * barTicks)
        #expect(lg_perform_replay_submit(kernel, &first, 1, limit(120, rate: 48_000), 1) == 1)
        #expect(lg_perform_replay_submit(kernel, &first, 1, limit(40, rate: 48_000), 2) == 1)
        #expect(lg_perform_replay_submit(kernel, &first, 1, limit(40, rate: 48_000) * 2, 3) == 0)
    }

    /// The whole way of a song in twelve parts: a take that begins in its tenth part renders with sound.
    @Test func aTakeFromTheTenthPartRenders() async throws {
        var song = Project(name: "Twelve parts", bars: 12)
        song.sections = (0..<12).map { Section(name: "Part \($0 + 1)", start: $0 * barTicks, length: barTicks) }
        song.patterns[0].chords = (0..<12).map { ChordEvent(tick: $0 * barTicks, duration: barTicks, chord: Chord(root: $0 % 12)) }
        try song.validate()
        let take = PerformanceTake(source: song, sampleRate: 48_000, durationFrames: 96_000,
                                   events: [PerformanceEvent(frame: 0, kind: .section, sectionID: song.sections[9].id)])
        try take.validate()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let receipt = try await OfflineRenderer.renderPerformance(take, to: url)
        #expect(receipt.peak > 0.001, "The export of such a take was silent")
    }
}
