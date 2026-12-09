import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 58 · `Project.applyFeel`: the per-track kernel feel (A1–A3, A11) built from the feel level and
/// the instruments. A classic song sends nothing and clears a reused kernel.
struct TrackFeelTests {
    static func render(_ project: Project, setup: (OpaquePointer) -> Void) throws -> [Float] {
        let kernel = try #require(lg_create(48000))
        defer { lg_destroy(kernel) }
        let notes = Compiler.notes(project).map { note in
            LGNote(tick: Int32(note.tick), duration: Int32(note.duration), pitch: Int32(note.pitch), velocity: Int32(note.velocity), track: Int32(note.track), pad: Int32(note.pad), instrument: Int32(note.instrument))
        }
        let accepted = notes.withUnsafeBufferPointer { buffer in lg_submit(kernel, buffer.baseAddress, Int32(buffer.count), project.bpm, 0, Int32(project.length), 1, 1) }
        #expect(accepted != 0)
        for (index, track) in project.tracks.enumerated() { _ = lg_preset_version(kernel, Int32(index), Int32(track.presetVersion)) }
        setup(kernel)
        lg_play(kernel, 1)
        var output = [Float](), left = [Float](repeating: 0, count: 4096), right = left
        for _ in 0..<60 {
            left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in lg_render(kernel, l.baseAddress, r.baseAddress, 4096) } }
            output += left
        }
        return output
    }

    static func sample(_ name: String) throws -> SampleAsset {
        try SampleAsset(kind: .instrument, name: name, bytes: Data(repeating: 7, count: 64))
    }

    @Test func aClassicSongSendsNothingAndClearsAReusedKernel() throws {
        let classic = Project.demo()
        #expect(classic.kernelFeel().isEmpty)
        var felt = classic
        felt.feel = .natural
        let plain = try Self.render(classic) { _ in }
        let live = try Self.render(classic) { kernel in
            #expect(felt.applyFeel(to: kernel))
            #expect(classic.applyFeel(to: kernel))
        }
        #expect(plain == live, "A classic song after a felt one sounds exactly as if feel was never set")
        let natural = try Self.render(classic) { kernel in #expect(felt.applyFeel(to: kernel)) }
        #expect(natural != plain)
        let again = try Self.render(classic) { kernel in _ = felt.applyFeel(to: kernel) }
        #expect(natural == again, "Two renders are identical")
    }

    @Test func aFeltSongFillsEveryTrackFromTheTable() throws {
        var project = Project.demo()
        project.feel = .natural
        project.tracks[0].instrumentSample = try Self.sample("Акустическое пианино")
        project.tracks[2].instrumentSample = try Self.sample("Synth bass")
        let table = project.kernelFeel(seedOrigin: 7680)
        #expect(table.count == project.tracks.count)
        for (feel, track) in zip(table, project.tracks) {
            #expect(feel.sameNoteFadeMs == 40 && feel.loopReleaseSeconds == 0.15 && feel.velocityCurve == 1.8)
            #expect(feel.pitchCents == 5 && feel.gainDB == 1.5 && feel.toneSpread == 0.1)
            #expect(feel.seedOrigin == 7680 && feel.identity == TrackFeel.identity(of: track.id) && feel.identity != 0)
        }
        #expect(table[0].releaseSeconds == 0.6 && table[0].velocityTone == 1, "Piano: 0.6 s, full velocity tone")
        #expect(table[1].releaseSeconds == 0 && table[1].velocityTone == 0.5, "Drums: no release, half the tone")
        #expect(table[2].releaseSeconds == 0.15 && table[2].velocityTone == 0.8, "A sampled bass: a tight release")
        let kernel = try #require(lg_create(48000))
        defer { lg_destroy(kernel) }
        #expect(project.applyFeel(to: kernel, seedOrigin: 7680))
        #expect(project.kernelFeel(seedOrigin: -5).allSatisfy { $0.seedOrigin == 0 })
        #expect(project.kernelFeel(seedOrigin: Int.max).allSatisfy { $0.seedOrigin == Int32.max })
    }

    @Test func theLoosestPartSetsTheSpreadAndOnTheGridEverywhereIsClassic() throws {
        var project = Project.demo()
        project.feel = .light
        #expect(project.kernelFeel().first?.pitchCents == 2.5)
        project.sections.append(MusicDomain.Section(name: "Chorus", start: barTicks * 4, length: barTicks * 4))
        project.sections[1].backing = SectionBacking(feel: .loose)
        #expect(abs((project.kernelFeel().first?.pitchCents ?? 0) - 6.5) < 1e-6, "Loose: 1.3×")
        project.feel = nil
        project.sections[1].backing = SectionBacking(feel: FeelLevel.none)
        #expect(project.kernelFeel().isEmpty)
        project.feel = .natural
        project.sections[0].backing = SectionBacking(feel: FeelLevel.none)
        project.sections[1].backing = SectionBacking(feel: FeelLevel.none)
        #expect(project.kernelFeel().isEmpty, "Every part on the grid overrides the song's feel")
    }

    @Test func aStudioSoundGetsItsOwnFeelOnAClassicSong() throws {
        var project = Project.demo()
        project.tracks[0].studioSound = "piano-v2"
        let table = project.kernelFeel()
        #expect(table.count == 3)
        #expect(table[0].velocityCurve == 1.2 && table[0].releaseSeconds == 0.6 && table[0].velocityTone == 0.5 && table[0].pitchCents == 2.5)
        #expect(table[1].identity == 0 && table[1].velocityCurve == 0 && table[2].sameNoteFadeMs == 0, "Other tracks stay classic")
        project.tracks[0].studioSound = "steel-guitar"
        #expect(project.kernelFeel()[0].releaseSeconds == 0.25)
    }

    @Test func releasesFollowTheInstrument() throws {
        var track = Track(role: .harmony)
        #expect(TrackFeel.release(for: track) == 0.25)
        track.instrumentSample = try Self.sample("Nylon guitar")
        #expect(TrackFeel.release(for: track) == 0.25)
        track.instrumentSample = try Self.sample("Нейлоновая гитара")
        #expect(TrackFeel.release(for: track) == 0.25)
        track.instrumentSample = try Self.sample("Acoustic piano")
        #expect(TrackFeel.release(for: track) == 0.6)
        track.instrumentSample = nil
        #expect(TrackFeel.kernelValue(for: track, level: .natural, seedOrigin: 0).releaseSeconds == 0, "Built-in voices have no sampled release")
        #expect(TrackFeel.identity(of: track.id) == TrackFeel.identity(of: track.id))
    }

    @Test func theKernelSeesVoicesAndBuildsStudioBanks() throws {
        let kernel = try #require(lg_create(48000))
        defer { lg_destroy(kernel) }
        #expect(SoundKernel.voices(kernel) == 0)
        let zones = [LGSampleZone2(pitch: 60, velocityTop: 60, variant: 0, offset: 0, frames: 1024, loopStart: 0),
                     LGSampleZone2(pitch: 60, velocityTop: 127, variant: 0, offset: 1024, frames: 1024, loopStart: 0),
                     LGSampleZone2(pitch: 60, velocityTop: 127, variant: 1, offset: 2048, frames: 1024, loopStart: 0)]
        let bank = try #require(SoundKernel.sampleBankV2(rate: 32000, zones: zones, pcm: Array(repeating: 100, count: 3072), ringsOut: false))
        lg_sample_release(bank)
        #expect(SoundKernel.sampleBankV2(rate: 32000, zones: Array(zones.reversed()), pcm: Array(repeating: 100, count: 3072), ringsOut: false) == nil)
    }
}
