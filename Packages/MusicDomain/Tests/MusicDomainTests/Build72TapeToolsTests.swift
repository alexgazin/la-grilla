import Foundation
import Testing
@testable import MusicDomain

/// 72 · «Лента» tools: pedals, journeys, harmony, the generator, the Claude assistant, preset links, latency probe.
@Suite struct Build72TapeToolsTests {
    // MARK: Pedals

    @Test func aShortPressIsASingleAfterTheDoubleWindow() {
        var reader = TapePedalGestureReader()
        #expect(reader.press(at: 0) == [])
        #expect(reader.release(at: 0.1) == [])
        #expect(reader.poll(at: 0.3) == [])
        #expect(abs((reader.nextDeadline ?? 0) - 0.45) < 1e-9)
        #expect(reader.poll(at: 0.5) == [.single])
        #expect(reader.poll(at: 0.6) == [])
    }

    @Test func twoQuickPressesAreADouble() {
        var reader = TapePedalGestureReader()
        _ = reader.press(at: 0); _ = reader.release(at: 0.08)
        #expect(reader.press(at: 0.3) == [.double])
        #expect(reader.release(at: 0.4) == [])
        #expect(reader.poll(at: 2) == [])
    }

    @Test func holdingIsALongPressOnceAndNoSingle() {
        var reader = TapePedalGestureReader()
        _ = reader.press(at: 0)
        #expect(reader.poll(at: 0.5) == [])
        #expect(reader.poll(at: 0.61) == [.long])
        #expect(reader.poll(at: 1.5) == [])
        #expect(reader.release(at: 2) == [])
        #expect(reader.poll(at: 3) == [])
        // Nobody polled: the long press comes on release.
        var other = TapePedalGestureReader()
        _ = other.press(at: 10)
        #expect(other.release(at: 10.7) == [.long])
        #expect(other.poll(at: 12) == [])
    }

    @Test func aLateSecondPressIsTwoSingles() {
        var reader = TapePedalGestureReader()
        _ = reader.press(at: 0); _ = reader.release(at: 0.1)
        #expect(reader.press(at: 0.5) == [.single])
        _ = reader.release(at: 0.6)
        #expect(reader.poll(at: 1) == [.single])
    }

    @Test func immediateSingleFiresOnPressAndStillReportsADouble() {
        var reader = TapePedalGestureReader(immediateSingle: true)
        #expect(reader.press(at: 0) == [.single])
        _ = reader.release(at: 0.1)
        #expect(reader.press(at: 0.3) == [.double])
        _ = reader.release(at: 0.35)
        #expect(reader.poll(at: 2) == [])
        #expect(reader.press(at: 3) == [.single])
        #expect(reader.poll(at: 3.7) == [.long])
        // Key auto-repeat while held is ignored.
        #expect(reader.press(at: 3.8) == [])
    }

    @Test func defaultPedalMap() {
        let map = TapePedalMap()
        #expect(map.action(for: .key("space"), gesture: .single) == .main)
        #expect(map.action(for: .key(" "), gesture: .single) == .main)
        #expect(map.action(for: .key("pageDown"), gesture: .double) == .stop)
        #expect(map.action(for: .key("rightArrow"), gesture: .long) == .clear)
        #expect(map.action(for: .key("leftArrow"), gesture: .single) == .undo)
        #expect(map.action(for: .key("upArrow"), gesture: .long) == .brake)
        #expect(map.action(for: .key("pageUp"), gesture: .double) == nil)
        #expect(map.action(for: .midiCC(channel: 3, controller: 64), gesture: .single) == .main)
        #expect(map.action(for: .midiCC(channel: 0, controller: 67), gesture: .single) == .nextScene)
        #expect(map.action(for: .midiCC(channel: 0, controller: 1), gesture: .single) == nil)
        #expect(map.hasDouble(.key("space")))
        #expect(!map.hasDouble(.key("leftArrow")))
        #expect(TapePedalMap.isPress(value: 127) && TapePedalMap.isPress(value: 64))
        #expect(!TapePedalMap.isPress(value: 63) && !TapePedalMap.isPress(value: 0))
    }

    @Test func learningReplacesAndMovesBindings() throws {
        var map = TapePedalMap()
        map.learn(.key("B"), gesture: .single, action: .undo)
        #expect(map.action(for: .key("b"), gesture: .single) == .undo)
        // No other pedal undoes on a single press any more.
        #expect(map.action(for: .key("leftArrow"), gesture: .single) == nil)
        #expect(map.action(for: .key("leftArrow"), gesture: .long) == .brake)
        map.learn(.key("b"), gesture: .single, action: .capture)
        #expect(map.action(for: .key("b"), gesture: .single) == .capture)
        #expect(map.bindings.filter { $0.input == .key("b") && $0.gesture == .single }.count == 1)
        // A learned channel wins over the any-channel default.
        map.learn(.midiCC(channel: 2, controller: 64), gesture: .single, action: .nextTape)
        #expect(map.action(for: .midiCC(channel: 2, controller: 64), gesture: .single) == .nextTape)
        let data = try JSONEncoder().encode(map)
        #expect(try JSONDecoder().decode(TapePedalMap.self, from: data) == map)
        map.reset()
        #expect(map == TapePedalMap())
    }

    // MARK: Journey

    @Test func journeyShapes() {
        let once = TapeJourney(minutes: 1, shape: .once, curve: .linear)
        #expect(once.position(elapsed: 0) == (0, false))
        #expect(abs(once.position(elapsed: 30).t - 0.5) < 1e-9)
        #expect(once.position(elapsed: 60) == (1, true))
        #expect(once.position(elapsed: 500) == (1, true))
        let ping = TapeJourney(minutes: 1, shape: .pingPong, curve: .linear)
        #expect(abs(ping.position(elapsed: 90).t - 0.5) < 1e-9)
        #expect(abs(ping.position(elapsed: 120).t) < 1e-9)
        #expect(abs(ping.position(elapsed: 150).t - 0.5) < 1e-9)
        #expect(!ping.position(elapsed: 10_000).finished)
        let there = TapeJourney(minutes: 1, shape: .there, curve: .linear)
        #expect(abs(there.position(elapsed: 90).t - 0.5) < 1e-9 && !there.position(elapsed: 90).finished)
        #expect(there.position(elapsed: 120) == (0, true))
        let ease = TapeJourney(minutes: 1, shape: .once, curve: .ease)
        #expect(abs(ease.position(elapsed: 15).t - 0.15625) < 1e-9)
        #expect(abs(ease.position(elapsed: 30).t - 0.5) < 1e-9)
    }

    @Test func journeyRepairsBadValues() throws {
        #expect(TapeJourney(minutes: 0).minutes == 0.25)
        #expect(TapeJourney(minutes: 99).minutes == 30)
        #expect(TapeJourney(minutes: .nan).minutes == 2)
        let decoded = try JSONDecoder().decode(TapeJourney.self, from: Data(#"{"minutes":-4,"shape":"spiral"}"#.utf8))
        #expect(decoded == TapeJourney(minutes: 0.25, shape: .once, curve: .ease))
        #expect(decoded.position(elapsed: .infinity).t == 0)
    }

    // MARK: Harmony

    @Test func safeIntervalsInMajorAndMinor() {
        let major = TapeHarmony.scaleIntervals(minor: false, scale: nil)
        #expect(major == [0, 2, 4, 5, 7, 9, 11])
        #expect(TapeHarmony.fit(0, scale: major) == 1)
        #expect(abs(TapeHarmony.fit(7, scale: major) - 6.0 / 7) < 1e-9)
        #expect(abs(TapeHarmony.fit(2, scale: major) - 5.0 / 7) < 1e-9)
        #expect(TapeHarmony.safeIntervals(scale: major) == [-24, -19, -17, -12, -7, -5, 0, 5, 7, 12, 17, 19, 24])
        let kurd = PitchSet(kind: "kurd", intervals: [0, 2, 3, 5, 7, 8, 10])
        #expect(TapeHarmony.scaleIntervals(minor: false, scale: kurd) == [0, 2, 3, 5, 7, 8, 10])
        #expect(TapeHarmony.scaleIntervals(minor: true, scale: nil) == TapeHarmony.naturalMinor)
        // A pentatonic keeps only unison and octaves.
        #expect(TapeHarmony.safeIntervals(scale: [0, 2, 4, 7, 9]) == [-24, -12, 0, 12, 24])
    }

    @Test func snappingGoesToTheNearestSafeInterval() {
        let major = TapeHarmony.major
        #expect(TapeHarmony.snap(2, scale: major) == 0)
        #expect(TapeHarmony.snap(6, scale: major) == 5)    // tie 5 / 7 → smaller jump
        #expect(TapeHarmony.snap(-6, scale: major) == -5)
        #expect(TapeHarmony.snap(11, scale: major) == 12)
        #expect(TapeHarmony.snap(40, scale: major) == 24)
        var settings = TapeSettings()
        settings.heads[1].semitones = 3; settings.heads[2].semitones = -10; settings.heads[3].semitones = 19
        let snapped = TapeHarmony.snapped(settings, scale: major)
        #expect(snapped.heads.map(\.semitones) == [0, 5, -12, 19])
    }

    // MARK: Generator

    @Test func mutationsAreDeterministicSmallAndSafe() {
        let base = TapeHarmony.snapped(TapePreset.eno.settings, scale: TapeHarmony.naturalMinor)
        let safe = Set(TapeHarmony.safeIntervals(scale: TapeHarmony.naturalMinor))
        var changed = 0
        for seed in UInt64(0)..<400 {
            let a = base.mutated(seed: seed, amount: 0.6, scale: TapeHarmony.naturalMinor)
            #expect(a == base.mutated(seed: seed, amount: 0.6, scale: TapeHarmony.naturalMinor))
            #expect(a == a.clamped())
            #expect(a.heads[0].on)
            #expect(a.heads.filter(\.on).count >= 2)
            #expect(a.heads.allSatisfy { safe.contains($0.semitones) })
            if a != base { changed += 1 }
        }
        #expect(changed > 300)
        // A long run keeps its promises too.
        var tape = base
        for seed in UInt64(1)...300 {
            tape = tape.mutated(seed: seed &* 7919, amount: 1, scale: TapeHarmony.naturalMinor)
            #expect(tape.heads[0].on && tape.heads.filter(\.on).count >= 2)
            #expect(tape.heads.allSatisfy { safe.contains($0.semitones) })
        }
    }

    @Test func aOneHeadTapeGetsASecondHead() {
        let one = TapePreset.unison.settings
        let next = one.mutated(seed: 5, amount: 0.5, scale: nil)
        #expect(next.heads.filter(\.on).count == 2)
        #expect(next.heads[0].on)
    }

    @Test func generatorCountsSteps() throws {
        let generator = TapeGenerator(on: true, minutes: 1, everySeconds: 12, amount: 0.4, seed: 9)
        #expect(generator.step(elapsed: 0) == 0)
        #expect(generator.step(elapsed: 11.9) == 0)
        #expect(generator.step(elapsed: 12) == 1)
        #expect(generator.step(elapsed: 59) == 4)
        #expect(generator.step(elapsed: 600) == 5)
        #expect(!generator.finished(elapsed: 59) && generator.finished(elapsed: 60))
        #expect(TapeGenerator().step(elapsed: 600) == 0)
        #expect(TapeGenerator(minutes: 500, everySeconds: 1).minutes == 60)
        #expect(TapeGenerator(minutes: 500, everySeconds: 1).everySeconds == 4)
        let base = TapePreset.generative.settings
        #expect(generator.evolve(base, to: 3) == generator.evolve(generator.evolve(base, to: 1), from: 1, to: 3))
        let decoded = try JSONDecoder().decode(TapeGenerator.self, from: Data(#"{"on":true}"#.utf8))
        #expect(decoded.minutes == 10 && decoded.everySeconds == 12 && decoded.on)
    }

    // MARK: Assistant

    static func input(_ request: String, settings: TapeSettings = TapePreset.octaves.settings) -> TapeTask.Input {
        TapeTask.Input(request: request, settings: settings, bpm: 90, keyName: "D minor", scale: TapeHarmony.naturalMinor, language: "ru")
    }

    @Test func offlineDarkerAndWiderInRussian() throws {
        let input = Self.input("сделай темнее и шире")
        let plan = try #require(TapeTask.offlinePlan(input))
        let advice = try TapeTask.result(plan, input: input).output
        let before = input.settings
        for i in 0..<3 where before.heads[i].on { #expect(advice.settings.heads[i].filter < before.heads[i].filter) }
        #expect(advice.settings.heads[3].on && advice.settings.heads[3].semitones == -12)
        #expect(advice.settings.age > before.age)
        #expect(abs(advice.settings.heads[1].pan) > abs(before.heads[1].pan))
        #expect(!advice.changes.isEmpty)
    }

    @Test func offlineEnglishWords() throws {
        let base = TapePreset.phasing.settings
        let bright = try #require(TapeTask.offlinePlan(Self.input("brighter, more space and slower please", settings: base)))
        let b = try TapeTask.result(bright, input: Self.input("", settings: base)).output.settings
        #expect(b.heads[0].filter > base.heads[0].filter)
        #expect(b.space > base.space && b.varispeed < base.varispeed && b.inertia > base.inertia)

        let fripp = try #require(TapeTask.offlinePlan(Self.input("Fripp with shimmer", settings: base)))
        let f = try TapeTask.result(fripp, input: Self.input("", settings: base)).output.settings
        #expect(f.feedback > 0.9 && f.decay > 0 && f.shimmer > base.shimmer)
        #expect(f.heads.contains { $0.on && $0.semitones == 12 })

        let basinski = try #require(TapeTask.offlinePlan(Self.input("распад как у Басински", settings: base)))
        let d = try TapeTask.result(basinski, input: Self.input("", settings: base)).output.settings
        #expect(d.decay >= 0.2 && d.age > base.age && d.heads[0].character == .warm)

        let reich = try #require(TapeTask.offlinePlan(Self.input("Reich phasing", settings: TapePreset.unison.settings)))
        let r = try TapeTask.result(reich, input: Self.input("", settings: TapePreset.unison.settings)).output.settings
        #expect(r.heads[1].on && abs(r.heads[1].cents - r.heads[0].cents) >= 2 && r.heads[2].walk > 0)

        let octave = try #require(TapeTask.offlinePlan(Self.input("октава вниз, задом наперёд, тише", settings: TapePreset.unison.settings)))
        let o = try TapeTask.result(octave, input: Self.input("", settings: TapePreset.unison.settings)).output.settings
        #expect(o.heads.contains { $0.on && $0.semitones == -12 })
        #expect(o.heads.contains { $0.on && $0.reverse })
        #expect(o.heads[0].level < TapePreset.unison.settings.heads[0].level)

        let chaos = try #require(TapeTask.offlinePlan(Self.input("more chaos and echo", settings: base)))
        let c = try TapeTask.result(chaos, input: Self.input("", settings: base)).output.settings
        #expect(c.drift > base.drift && c.wow > base.wow && c.heads.contains { $0.character == .grains } && c.heads.contains { $0.feed > 0 })

        #expect(TapeTask.offlinePlan(Self.input("hello there")) == nil)
        #expect(TapeTask.offlinePlan(Self.input("enough")) == nil)
    }

    @Test func resultSnapsClampsAndRejectsEmptyPlans() throws {
        let input = Self.input("anything")
        let plan = TapePlan(summary: "  Shifted.  ", heads: [
            .init(index: 1, semitones: 4, pan: 3, character: "Grains", feed: 2),
            .init(index: 7, level: 0.5),
            .init(index: 2, character: "laser"),
        ], global: .init(decay: -1, shimmer: 0.5))
        let result = try TapeTask.result(plan, input: input)
        let settings = result.output.settings
        #expect(settings.heads[1].semitones == 5)
        #expect(settings.heads[1].pan == 1 && settings.heads[1].feed == 0.9 && settings.heads[1].character == .grains)
        #expect(settings.decay == 0 && settings.shimmer == 0.5)
        #expect(settings == settings.clamped())
        #expect(result.output.summary == "Shifted.")
        #expect(result.repairs.count >= 3)
        #expect(result.output.changes.contains { $0.hasPrefix("Head 2:") })
        #expect(throws: ClaudeComposerError.self) { try TapeTask.result(TapePlan(summary: "x"), input: input) }
        #expect(throws: ClaudeComposerError.self) {
            try TapeTask.result(TapePlan(summary: "x", heads: [.init(index: 0)], global: .init()), input: input)
        }
        let fixture = try TapeTask.result(TapeTask.fixturePlan(input), input: input)
        #expect(fixture.output.settings.heads[1].semitones == -12)
    }

    @Test func schemaAndContent() throws {
        let data = try TapeTask.schema.data()
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"semitones\"") && text.contains("\"shimmer\"") && text.contains("\"grains\""))
        let content = try TapeTask.content(Self.input("сделай как Эно"))
        guard case .text(let body) = try #require(content.first) else { Issue.record("no text"); return }
        #expect(body.contains("сделай как Эно"))
        #expect(body.contains("\"heads\"") && body.contains("\"feedback\""))
        #expect(body.contains("D minor") && body.contains("-7 -5 0 5 7"))
        #expect(body.contains("Russian"))
        // The plan round-trips through the Messages envelope.
        let envelope = try ClaudePipeline.envelope(TapeTask.fixturePlan(Self.input("x")))
        let (decoded, _) = try ClaudePipeline.decode(TapeTask.self, data: envelope, input: Self.input("x"))
        #expect(decoded.output.settings.heads[1].on)
        #expect(TapeTask.profile.id == "tape")
    }

    // MARK: Preset codes

    @Test func presetCodeRoundTrip() throws {
        for preset in TapeArtistPresets.handpan + TapePreset.allCases.map({ TapeUserPreset(name: $0.title, settings: $0.settings) }) {
            let code = TapePresetCode.encode(preset.settings, name: preset.name)
            #expect(!code.contains("=") && !code.contains("+") && !code.contains("/"))
            let decoded = try #require(TapePresetCode.decode(code))
            #expect(decoded.name == preset.name)
            #expect(decoded.settings == preset.settings.clamped())
            let url = TapePresetCode.link(preset.settings, name: preset.name)
            #expect(url.absoluteString.hasPrefix("lagrilla://tape?p="))
            #expect(try #require(TapePresetCode.parse(url)).settings == preset.settings.clamped())
        }
        // Default knobs are left out: a plain tape is short.
        #expect(TapePresetCode.encode(TapeSettings(), name: "x").count < 120)
        // Padding is accepted.
        let code = TapePresetCode.encode(TapePreset.eno.settings, name: "Eno")
        let padded = code + String(repeating: "=", count: (4 - code.count % 4) % 4)
        #expect(TapePresetCode.decode(padded)?.name == "Eno")
    }

    @Test func tamperedAndForeignCodesAreRefused() {
        let code = TapePresetCode.encode(TapePreset.shimmer.settings, name: "Halo")
        var chars = Array(code)
        for position in [5, chars.count / 2, chars.count - 3] {
            var tampered = chars
            tampered[position] = tampered[position] == "A" ? "B" : "A"
            #expect(TapePresetCode.decode(String(tampered)) == nil)
        }
        chars.removeLast(2)
        #expect(TapePresetCode.decode(String(chars)) == nil)
        #expect(TapePresetCode.decode("") == nil)
        #expect(TapePresetCode.decode("not a code!") == nil)
        #expect(TapePresetCode.decode(String(repeating: "A", count: 9000)) == nil)
        #expect(TapePresetCode.parse(URL(string: "lagrilla://remix?p=\(code)")!) == nil)
        #expect(TapePresetCode.parse(URL(string: "https://tape?p=\(code)")!) == nil)
        #expect(TapePresetCode.parse(URL(string: "lagrilla://tape")!) == nil)
    }

    @Test func oldPresetsDecode() throws {
        // Build 71: no created date, no 72 knobs.
        let json = #"{"id":"7A9E7200-0000-4000-8000-000000000099","name":"Old","settings":{"heads":[{"on":true,"semitones":12,"level":0.5}],"inertia":1,"bars":4}}"#
        let preset = try JSONDecoder().decode(TapeUserPreset.self, from: Data(json.utf8))
        #expect(preset.name == "Old" && preset.settings.heads.count == 4)
        #expect(preset.settings.heads[0].semitones == 12 && preset.settings.heads[0].feed == 0 && preset.settings.decay == 0)
        #expect(preset.created == Date(timeIntervalSinceReferenceDate: 0))
        let data = try JSONEncoder().encode(preset)
        #expect(try JSONDecoder().decode(TapeUserPreset.self, from: data) == preset)
    }

    @Test func artistPresetsAreStableAndUseTheNewKnobs() {
        let presets = TapeArtistPresets.handpan
        #expect(presets.count == 6)
        #expect(Set(presets.map(\.id)).count == 6)
        #expect(presets.map(\.id) == TapeArtistPresets.handpan.map(\.id))
        #expect(presets.allSatisfy { $0.name.hasPrefix("Handpan: ") && $0.settings == $0.settings.clamped() })
        let heads = presets.flatMap(\.settings.heads)
        #expect(heads.contains { $0.character != .clean } && heads.contains { $0.feed > 0 })
        #expect(heads.contains { $0.nudge > 0 } && heads.contains { $0.walk > 0 })
        #expect(presets.contains { $0.settings.decay > 0 } && presets.contains { $0.settings.shimmer > 0 })
        let safe = Set(TapeHarmony.safeIntervals(scale: TapeHarmony.naturalMinor))
        #expect(heads.allSatisfy { safe.contains($0.semitones) })
    }

    // MARK: Latency

    static func recording(rate: Double, delayFrames: Int, gain: Float = 0.3, noise: Float = 0.004, skip: Set<Int> = []) -> [Float] {
        let times = TapeLatencyProbe.clickTimes(rate: rate), burst = TapeLatencyProbe.click(rate: rate)
        var random = TapeRandom(seed: 42)
        var out = (0..<Int(rate * 4.5)).map { _ in Float(random.unit() * 2 - 1) * noise }
        for (n, t) in times.enumerated() where !skip.contains(n) {
            for (i, x) in burst.enumerated() where t + delayFrames + i < out.count { out[t + delayFrames + i] += x * gain }
        }
        return out
    }

    @Test func probeSignal() {
        let rate = 48_000.0
        #expect(TapeLatencyProbe.clickTimes(rate: rate) == [12_000, 36_000, 60_000, 84_000, 108_000, 132_000, 156_000, 180_000])
        let click = TapeLatencyProbe.click(rate: rate)
        #expect(click.count == 96)
        #expect(abs((click.map(abs).max() ?? 0) - 0.5) < 1e-6)
        #expect(abs(click.first!) < 1e-6 && abs(click.last!) < 0.01)
        #expect(TapeLatencyProbe.signal(rate: rate).count > 180_000)
    }

    @Test func probeFindsTheRoundTrip() throws {
        for rate in [48_000.0, 44_100.0] {
            let delay = Int((0.0234 * rate).rounded())
            let result = TapeLatencyProbe.measure(recording: Self.recording(rate: rate, delayFrames: delay), rate: rate)
            let ms = try #require(result.milliseconds)
            #expect(abs(ms - 23.4) <= 1)
            #expect(result.accepted == 8 && result.confidence > 0.7)
        }
        // A quiet return (−20 dB) still works; one under the 0.02 floor is not heard.
        let quiet = TapeLatencyProbe.measure(recording: Self.recording(rate: 48_000, delayFrames: 1123, gain: 0.1, noise: 0.002), rate: 48_000)
        #expect(TapeLatencyProbe.measure(recording: Self.recording(rate: 48_000, delayFrames: 1123, gain: 0.02, noise: 0.001), rate: 48_000).milliseconds == nil)
        #expect(abs(try #require(quiet.milliseconds) - 23.4) <= 1)
    }

    @Test func probeNeedsFourClicks() throws {
        let rate = 48_000.0
        #expect(TapeLatencyProbe.measure(recording: [Float](repeating: 0, count: 220_000), rate: rate).milliseconds == nil)
        #expect(TapeLatencyProbe.measure(recording: Self.recording(rate: rate, delayFrames: 0, gain: 0), rate: rate).milliseconds == nil)
        let some = TapeLatencyProbe.measure(recording: Self.recording(rate: rate, delayFrames: 1123, skip: [1, 4, 6]), rate: rate)
        #expect(some.accepted == 5)
        #expect(abs(try #require(some.milliseconds) - 23.4) <= 1)
        let few = TapeLatencyProbe.measure(recording: Self.recording(rate: rate, delayFrames: 1123, skip: [0, 2, 3, 5, 7]), rate: rate)
        #expect(few.milliseconds == nil && few.accepted == 3)
        #expect(TapeLatencyProbe.measure(recording: [], rate: rate).milliseconds == nil)
    }
}
