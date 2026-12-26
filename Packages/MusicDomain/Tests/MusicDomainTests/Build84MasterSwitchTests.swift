import AudioDSP
import Foundation
import Testing
@testable import MusicDomain

/// 84 · A song that waits for the next bar brings its master with it.
///
/// While the song plays, a new one (the other side of A/B in the composer, Undo or Redo of an applied plan) is taken at the next bar, with
/// its notes and faders. Its master was adopted at the next block instead: for up to a bar the old song played through a make-up gain
/// made for much lower faders, often 10 to 18 dB of it.
struct Build84MasterSwitchTests {
    private static let bar = 96_000   // four beats at 120 BPM and 48 kHz

    private func submit(_ kernel: OpaquePointer, revision: Int32, gain: Float) {
        let notes = (0..<16).map { LGNote(tick: Int32($0 * 960), duration: 800, pitch: 60, velocity: 100, track: 0, pad: -1, instrument: 0) }
        var track = LGProjectTrack(mix: LGTrackMix(gainDB: gain, pan: 0, audible: 1), presetVersion: 2, instrument: 0, midiChannel: 0, identity: 7)
        #expect(lg_submit_project(kernel, notes, Int32(notes.count), 120, 0, Int32(4 * barTicks), 1, revision, 11, &track, 1, 0, 0, 0) != 0)
    }

    private func master(gain: Double) -> LGMaster2 {
        var mastering = Mastering.suggested(for: .streaming)
        mastering.gainDB = gain
        return mastering.kernelSettings(faderDB: 0)
    }

    private func render(_ kernel: OpaquePointer, frames: Int, into out: inout [Float], block: Int = 512) {
        var left = [Float](repeating: 0, count: block), right = left, remaining = frames
        while remaining > 0 {
            let count = min(remaining, block)
            lg_render(kernel, &left, &right, Int32(count))
            out.append(contentsOf: left.prefix(count))
            remaining -= count
        }
    }

    /// Half a bar of the first song, then (with `change`) the second one, 12 dB lower with 12 dB of make-up gain, and a bar and a half more.
    private func play(block: Int = 512, change: ((OpaquePointer) -> Void)? = nil) throws -> [Float] {
        let kernel = try #require(lg_create(48_000))
        defer { lg_destroy(kernel) }
        var out: [Float] = []
        submit(kernel, revision: 1, gain: 0)
        lg_restart(kernel)
        render(kernel, frames: Self.bar / 2, into: &out, block: block)
        change?(kernel)
        render(kernel, frames: Self.bar * 3 / 2, into: &out, block: block)
        return out
    }

    private func power(_ samples: ArraySlice<Float>) -> Double { samples.reduce(0) { $0 + Double($1) * Double($1) } / Double(max(1, samples.count)) }

    @Test(arguments: [256, 512, 4096])
    func theMasterComesWithItsSong(block: Int) throws {
        let plain = try play(block: block)
        #expect(power(plain[0..<Self.bar]) > 1e-6, "The first song sounds")
        let settings = master(gain: 12)
        let staged = try play(block: block) { kernel in
            submit(kernel, revision: 2, gain: -12)
            var value = settings
            #expect(lg_master2_at(kernel, &value, 2) == 1)
        }
        #expect(Array(staged[0..<Self.bar - 1]) == Array(plain[0..<Self.bar - 1]), "Until the bar line nothing of the new song is heard")
        #expect(staged[(Self.bar + 4800)...] != plain[(Self.bar + 4800)...], "Then it plays")
        // The new song is as loud as the old one: its gain makes up for its faders, from the bar line on.
        for beat in 0..<4 {
            let range = (Self.bar + beat * 24_000)..<(Self.bar + (beat + 1) * 24_000)
            let change = 10 * log10(power(staged[range]) / power(plain[range]))
            #expect(abs(change) < 3.5, "Beat \(beat + 1) after the bar line: \(change) dB")
        }
        // What happened before: the gain at once, over the old faders.
        let early = try play(block: block) { kernel in
            submit(kernel, revision: 2, gain: -12)
            var value = settings
            #expect(lg_master2(kernel, &value) == 1)
        }
        let jump = 10 * log10(power(early[Self.bar / 2 + 4800..<Self.bar]) / power(plain[Self.bar / 2 + 4800..<Self.bar]))
        #expect(jump > 3, "Without the revision the old song jumps up by \(jump) dB")
    }

    /// A change of the mix while the song waits replaces its settings; with nothing waiting a change acts at once.
    @Test func aLaterChangeReplacesTheWaitingOne() throws {
        func run(_ gains: [Double], revision: Int32) throws -> [Float] {
            try play { kernel in
                submit(kernel, revision: 2, gain: -12)
                for gain in gains { var value = master(gain: gain); #expect(lg_master2_at(kernel, &value, revision) == 1) }
            }
        }
        #expect(try run([18, 3], revision: 2) == run([3], revision: 2))
        let kernel = try #require(lg_create(48_000))
        defer { lg_destroy(kernel) }
        var out: [Float] = []
        submit(kernel, revision: 1, gain: -12)
        lg_restart(kernel)
        render(kernel, frames: 24_000, into: &out)
        var value = master(gain: 12)
        #expect(lg_master2_at(kernel, &value, 1) == 1, "The song of revision 1 plays already")
        render(kernel, frames: 24_000, into: &out)
        #expect(10 * log10(power(out[28_800..<48_000]) / power(out[4_800..<24_000])) > 6)
        #expect(lg_master2_at(kernel, &value, -1) == 0)
    }

    /// The app's own call: a submitted project hands its revision on.
    @Test func aProjectHandsItsRevisionOn() throws {
        var song = Project.demo()
        song.mastering = Mastering.suggested(for: .streaming)
        song.mastering?.gainDB = 12
        let out = try play { kernel in
            submit(kernel, revision: 2, gain: -12)
            #expect(song.applyMastering(to: kernel, revision: 2))
        }
        #expect(try Array(out[0..<Self.bar - 1]) == Array(play()[0..<Self.bar - 1]))
    }
}
