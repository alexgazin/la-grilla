import Foundation
import Testing
@testable import MusicDomain

/// 71 · «Лента»: the four-head tape loop, its knobs, scenes and what it leaves in the song.
@Suite struct Build71TapeTests {
    static let rate = 48_000.0
    static let side = Float(cos(Double.pi / 4))

    /// One head, flat, centred, no space: what it plays is the tape times the centre pan.
    static func plain(_ edit: (inout TapeHead) -> Void = { _ in }) -> TapeSettings {
        var head = TapeHead(level: 1, space: 0)
        edit(&head)
        return TapeSettings(heads: [head, TapeHead(on: false), TapeHead(on: false), TapeHead(on: false)], inertia: 0, space: 0)
    }

    static func sine(_ frames: Int, hz: Double = 220, amplitude: Float = 0.5) -> [Float] {
        (0..<frames).map { Float(sin(2 * .pi * hz * Double($0) / rate)) * amplitude }
    }

    static func run(_ looper: TapeLooper, input: [Float]? = nil, frames: Int, block: Int = 256) -> (left: [Float], right: [Float]) {
        var left = [Float](repeating: 0, count: frames), right = [Float](repeating: 0, count: frames)
        var at = 0
        while at < frames {
            let count = min(block, frames - at)
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    if let input {
                        input.withUnsafeBufferPointer { i in looper.process(input: i.baseAddress! + at, left: l.baseAddress! + at, right: r.baseAddress! + at, frames: count) }
                    } else {
                        looper.process(input: nil, left: l.baseAddress! + at, right: r.baseAddress! + at, frames: count)
                    }
                }
            }
            at += count
        }
        return (left, right)
    }

    @Test func atSpeedOneTheHeadPlaysTheTapeBack() {
        let tape = Self.sine(24_000)
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 2)
        looper.apply(Self.plain())
        looper.load(tape)
        let out = Self.run(looper, frames: 40_000)
        for n in stride(from: 12_000, to: 23_000, by: 97) {
            #expect(abs(out.left[n] - tape[n] * Self.side) < 0.002)
            #expect(abs(out.left[n] - out.right[n]) < 0.0001)
        }
        // The loop comes round again.
        for n in stride(from: 30_000, to: 39_000, by: 131) { #expect(abs(out.left[n] - tape[n - 24_000] * Self.side) < 0.002) }
        #expect(looper.currentMode == .playing)
        #expect(looper.currentLoopFrames == 24_000)
    }

    @Test func anOctaveUpReadsTwiceAsFast() {
        let tape = Self.sine(48_000, hz: 110)
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 2)
        looper.apply(Self.plain { $0.semitones = 12 })
        looper.load(tape)
        let out = Self.run(looper, frames: 20_000)
        for n in stride(from: 4_000, to: 19_000, by: 89) { #expect(abs(out.left[n] - tape[2 * n] * Self.side) < 0.002) }
        #expect(abs(TapeHead(semitones: 12).speed - 2) < 1e-12)
        #expect(abs(TapeHead(semitones: -12).speed - 0.5) < 1e-12)
        #expect(abs(TapeHead(cents: 1200).clamped().speed - pow(2, 50.0 / 1200)) < 1e-12)
    }

    @Test func reverseReadsTheTapeBackwards() {
        let tape = (0..<20_000).map { Float($0) / 40_000 }
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        looper.apply(Self.plain { $0.reverse = true })
        looper.load(tape)
        let out = Self.run(looper, frames: 15_000)
        for n in stride(from: 6_000, to: 15_000, by: 101) { #expect(abs(out.left[n] - tape[19_999 - n] * Self.side) < 0.001) }
    }

    @Test func aHeadStaysInsideItsWindow() {
        let tape = (0..<40_000).map { Float($0) / 100_000 }
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        looper.apply(Self.plain { $0.start = 0.25; $0.length = 0.5 })
        looper.load(tape)
        let out = Self.run(looper, frames: 60_000)
        // The window is frames 10 000..<30 000 and repeats every 20 000.
        for n in stride(from: 6_000, to: 60_000, by: 113) where n % 20_000 > 400 && n % 20_000 < 19_600 {
            #expect(abs(out.left[n] - tape[10_000 + n % 20_000] * Self.side) < 0.001)
        }
        let biggest = out.left.map { $0 / Self.side }.max() ?? 0
        #expect(biggest <= tape[29_999] + 0.001)
    }

    @Test func panKeepsThePowerAndMovesTheSound() {
        let tape = [Float](repeating: 0.4, count: 9_600)
        for pan in [-1.0, -0.5, 0, 0.3, 1] {
            let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
            looper.apply(Self.plain { $0.pan = pan })
            looper.load(tape)
            let out = Self.run(looper, frames: 6_000)
            let l = out.left[5_000], r = out.right[5_000]
            #expect(abs((l * l + r * r).squareRoot() - 0.4) < 0.002)
            if pan == -1 { #expect(abs(r) < 0.0005) }
            if pan == 1 { #expect(abs(l) < 0.0005) }
        }
    }

    @Test func aFixedLengthRecordingClosesByItself() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 2)
        looper.apply(Self.plain())
        looper.setLength(frames: 4_800)
        looper.record()
        let input = Self.sine(10_000)
        _ = Self.run(looper, input: input, frames: 10_000)
        #expect(looper.currentMode == .playing)
        #expect(looper.currentLoopFrames == 4_800)
        let loop = looper.loopSamples()
        #expect(loop.count == 4_800)
        #expect(abs(loop[1_234] - input[1_234]) < 1e-6)
        let bars = TapeSettings(bars: 2)
        #expect(bars.loopFrames(bpm: 120, rate: 48_000) == 192_000)
        #expect(TapeSettings(bars: 0).loopFrames(bpm: 120, rate: 48_000) == nil)
    }

    @Test func aFreeLoopIsAsLongAsThePlaying() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 2)
        looper.apply(Self.plain())
        looper.record()
        _ = Self.run(looper, input: Self.sine(12_288), frames: 12_288)
        #expect(looper.currentMode == .recording)
        #expect(abs(looper.recordedSeconds - 12_288 / Self.rate) < 1e-9)
        looper.play()
        _ = Self.run(looper, frames: 256)
        #expect(looper.currentLoopFrames == 12_288)
        #expect(looper.currentMode == .playing)
    }

    @Test func armedTheFirstNoteStartsTheTapeWithItsAttack() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 2)
        var settings = Self.plain(); settings.threshold = 0.1
        looper.apply(settings)
        looper.setLength(frames: 4_800)
        looper.arm()
        var input = [Float](repeating: 0.01, count: 20_000)
        for n in 10_000..<20_000 { input[n] = n == 10_000 ? 0.05 : 0.3 }
        input[9_999] = 0.07; input[10_000] = 0.08
        _ = Self.run(looper, input: Array(input[0..<9_000]), frames: 9_000)
        #expect(looper.currentMode == .armed)
        _ = Self.run(looper, input: Array(input[9_000..<20_000]), frames: 11_000)
        #expect(looper.currentLoopFrames == 4_800)
        let loop = looper.loopSamples()
        // 12 ms of what came before the trigger leads the loop, so the attack is whole.
        let preroll = Int(Self.rate * 0.012)
        #expect(abs(loop[preroll] - 0.3) < 1e-6)
        #expect(abs(loop[preroll - 1] - 0.08) < 1e-6)
        #expect(abs(loop[preroll - 2] - 0.07) < 1e-6)
        #expect(abs(loop[0] - 0.01) < 1e-6)
    }

    @Test func soundOnSoundFadesTheOldPassAndCanBeTakenBack() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        var settings = Self.plain(); settings.feedback = 0.5
        looper.apply(settings)
        looper.load([Float](repeating: 0.4, count: 4_800))
        _ = Self.run(looper, frames: 256)
        looper.overdub()
        let added = [Float](repeating: 0.1, count: 4_800)
        _ = Self.run(looper, input: added, frames: 4_800)
        #expect(looper.currentMode == .overdubbing)
        #expect(looper.loopSamples().allSatisfy { abs($0 - 0.3) < 1e-6 })
        #expect(looper.canUndo)
        looper.undoLayer()
        _ = Self.run(looper, frames: 256)
        #expect(looper.loopSamples().allSatisfy { abs($0 - 0.4) < 1e-6 })
        #expect(looper.currentMode == .playing)
        #expect(!looper.canUndo)
    }

    @Test func inertiaLetsTheSpeedGlide() {
        func advance(inertia: Double) -> Double {
            let looper = TapeLooper(rate: Self.rate, maximumSeconds: 2)
            var settings = Self.plain(); settings.inertia = inertia
            looper.apply(settings)
            looper.load(Self.sine(96_000))
            _ = Self.run(looper, frames: 4_096)
            let before = looper.headPositions()[0]
            settings.heads[0].semitones = 12
            looper.apply(settings)
            _ = Self.run(looper, frames: 9_600)
            return (looper.headPositions()[0] - before) * 96_000
        }
        let sudden = advance(inertia: 0), heavy = advance(inertia: 2)
        #expect(abs(sudden - 19_200) < 300)
        #expect(heavy > 9_600 && heavy < 12_000)
    }

    @Test func theBrakeStopsTheTapeAndItStartsAgain() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 2)
        looper.apply(Self.plain())
        looper.load(Self.sine(96_000))
        _ = Self.run(looper, frames: 4_800)
        looper.setBrake(true)
        _ = Self.run(looper, frames: 96_000)
        let held = looper.headPositions()[0]
        let quiet = Self.run(looper, frames: 4_800)
        #expect(quiet.left.allSatisfy { abs($0) < 0.001 })
        #expect(abs(looper.headPositions()[0] - held) < 0.001)
        looper.setBrake(false)
        _ = Self.run(looper, frames: 96_000)
        let moving = Self.run(looper, frames: 4_800)
        #expect(moving.left.map(abs).max()! > 0.3)
    }

    @Test func theSpaceRingsOnAfterTheTapeStops() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        var settings = Self.plain { $0.space = 1 }; settings.space = 1
        looper.apply(settings)
        looper.load(Self.sine(9_600))
        _ = Self.run(looper, frames: 9_600)
        looper.stop()
        let tail = Self.run(looper, frames: 24_000)
        #expect(looper.currentMode == .stopped)
        let early = tail.left[0..<4_800].map(abs).max()!, late = tail.left[19_200..<24_000].map(abs).max()!
        #expect(early > 0.01)
        #expect(late < early)
    }

    @Test func theSameKnobsGiveTheSameSoundWhateverTheBuffer() {
        let phrase = TapeDemo.phrase(rate: Self.rate, bpm: 120, bars: 1)
        var settings = TapePreset.generative.settings
        settings.age = 0.4; settings.wow = 0.5
        func render(block: Int) -> [Float] {
            let looper = TapeLooper(rate: Self.rate, maximumSeconds: 3)
            looper.apply(settings)
            looper.load(phrase)
            return Self.run(looper, frames: 30_000, block: block).left
        }
        let a = render(block: 512), b = render(block: 512), c = render(block: 128)
        #expect(a == b)
        #expect(a == c)
        let printed = TapeLooper.render(phrase, settings: settings, rate: Self.rate, frames: 30_000).left
        #expect(printed == a)
        #expect(a.contains { abs($0) > 0.05 })
    }

    @Test func everyPresetIsAPlayableTape() {
        for preset in TapePreset.allCases {
            let settings = preset.settings
            #expect(settings == settings.clamped(), "\(preset)")
            #expect(settings.heads.count == 4)
            #expect(settings.heads.contains { $0.on && $0.level > 0 }, "\(preset)")
            let printed = TapeLooper.render(TapeDemo.phrase(rate: 24_000, bpm: 100, bars: 1), settings: settings, rate: 24_000, frames: 24_000)
            let peak = max(printed.left.map(abs).max()!, printed.right.map(abs).max()!)
            #expect(peak > 0.02 && peak <= 1, "\(preset)")
            #expect(!printed.left.contains { !$0.isFinite })
        }
        #expect(Set(TapePreset.allCases.map(\.title)).count == TapePreset.allCases.count)
    }

    @Test func scenesMorphFromOneToTheOther() {
        let a = TapePreset.unison.settings, b = TapePreset.octaves.settings
        let start = TapeSettings.blend(a, b, 0), end = TapeSettings.blend(a, b, 1), middle = TapeSettings.blend(a, b, 0.5)
        #expect(start.heads[0].level == a.heads[0].level)
        #expect(start.heads[1].level == 0)
        #expect(end.heads[1].level == b.heads[1].level)
        #expect(end.heads[2].semitones == 19)
        #expect(middle.heads[1].semitones == -6)
        #expect(abs(middle.space - (a.space + b.space) / 2) < 1e-9)
        #expect(start.heads[3].on == false)
    }

    @Test func surpriseIsMusicalAndRepeatable() {
        let base = TapeSettings(bars: 4)
        let one = base.surprise(seed: 42), again = base.surprise(seed: 42), other = base.surprise(seed: 43)
        #expect(one == again)
        #expect(one != other)
        #expect(one.bars == 4)
        #expect(one.heads[0].on && one.heads[0].semitones == 0)
        let allowed: Set<Int> = [0, 12, -12, 7, -5, 19, 5, 24, -24]
        for seed in 0..<40 {
            let tape = base.surprise(seed: UInt64(seed))
            #expect(tape == tape.clamped())
            #expect(tape.heads.allSatisfy { allowed.contains($0.semitones) })
        }
    }

    @Test func driftWandersTheSameWayEveryTime() {
        var settings = Self.plain(); settings.drift = 1
        func positions() -> [Double] {
            let looper = TapeLooper(rate: Self.rate, maximumSeconds: 2)
            looper.apply(settings)
            looper.load(Self.sine(96_000))
            _ = Self.run(looper, frames: 48_000)
            return looper.headPositions()
        }
        #expect(positions() == positions())
        // A wandering head is not where a steady one would be, but close.
        let steady = 48_000.0 / 96_000
        let wandered = positions()[0]
        #expect(abs(wandered - steady) < 0.01)
    }

    @Test func thePerformanceIsCaptured() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        looper.apply(Self.plain())
        looper.load(Self.sine(9_600))
        looper.beginCapture(seconds: 0.1)
        let out = Self.run(looper, frames: 6_000)
        #expect(looper.captureFull)
        looper.stopCapture()
        let captured = looper.captured()
        #expect(captured.left.count == 4_800)
        #expect(captured.left == Array(out.left[0..<4_800]))
        #expect(captured.right == Array(out.right[0..<4_800]))
        looper.releaseCapture()
        #expect(looper.captured().left.isEmpty)
    }

    @Test func clearEmptiesTheTape() {
        let looper = TapeLooper(rate: Self.rate, maximumSeconds: 1)
        looper.load(Self.sine(9_600))
        _ = Self.run(looper, frames: 512)
        #expect(looper.waveform(bins: 32).count == 32)
        #expect(looper.waveform(bins: 32).allSatisfy { $0 > 0.3 })
        looper.clear()
        _ = Self.run(looper, frames: 512)
        #expect(looper.currentMode == .empty)
        #expect(looper.loopSamples().isEmpty)
        #expect(looper.waveform(bins: 8) == Array(repeating: 0, count: 8))
    }

    @Test func savedSettingsMissingNewKnobsKeepTheirDefaults() throws {
        let json = #"{"heads":[{"on":true,"start":0,"length":1,"semitones":7,"cents":0,"reverse":false,"pan":0,"level":0.5,"filter":0,"space":0.2}],"bars":4}"#
        let settings = try JSONDecoder().decode(TapeSettings.self, from: Data(json.utf8))
        #expect(settings.heads.count == 4)
        #expect(settings.heads[0].semitones == 7)
        #expect(settings.heads[1].on == false)
        #expect(settings.bars == 4)
        #expect(settings.space == 0.35 && settings.autoStart)
        let round = try JSONDecoder().decode(TapeSettings.self, from: JSONEncoder().encode(TapePreset.shimmer.settings))
        #expect(round == TapePreset.shimmer.settings)
    }

    @Test func thePrintGoesOnItsOwnTrack() throws {
        var song = Project(name: "Ambient")
        var record = Build70StudioTakeTests.record(.tape)
        record.duration = 8
        let first = try TapeTake.place(record, at: 0, in: &song)
        var second = Build70StudioTakeTests.record(.tape)
        second.sha256 = String(repeating: "b", count: 64)
        let next = try TapeTake.place(second, at: 1_920, in: &song)
        #expect(first != next)
        let names = (song.audioTracks ?? []).map(\.name)
        #expect(names.contains("Tape") && names.contains("Tape 2"))
        #expect(song.audioTracks?.first { $0.id == next }?.clips.first?.start == 1_920)
        #expect(song.tracks.allSatisfy { !$0.mute })
        #expect(throws: (any Error).self) { try TapeTake.place(Build70StudioTakeTests.record(.microphone), in: &song) }
        #expect(TapeTake.frames(bars: 4, bpm: 120, rate: 48_000) == 384_000)
        #expect(TapeTake.frames(bars: 400, bpm: 60, rate: 1_000) == 180_000)
    }

    @Test func theDemoPhraseIsAHandpanInDKurd() {
        let phrase = TapeDemo.phrase(rate: 48_000, bpm: 90, bars: 2)
        #expect(phrase.count == 256_000)
        let peak = phrase.map(abs).max()!
        #expect(peak > 0.2 && peak < 0.9)
        #expect(TapeHead(semitones: 7).intervalName == "Fifth up")
        #expect(TapeHead(semitones: 3).intervalName == "+3")
    }
}
