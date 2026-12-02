import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 60 · Latency lab (architect B2 `LatencyLabTests`, group L): the acceptance rule (6 of 8 found,
/// spread ≤ 2 ms), writing the per-route calibration, the Bluetooth policy, the low-latency fallback
/// state machine, touch → sound, verify, the UI fixtures and the lab's strings.
struct LatencyLabTests {
    // MARK: Acceptance

    @Test func eightAgreeingProbesAreAcceptedAtTheirMedian() {
        let trips: [Double?] = [23.1, 23.4, 22.9, 23.0, 23.2, 23.3, 22.8, 23.1]
        guard case .accepted(let result) = LatencyLab.evaluate(roundTrips: trips, levelDB: -30, systemMilliseconds: 19.04) else {
            Issue.record("accepted"); return
        }
        #expect(result.milliseconds == 23.1 && result.found == 8 && result.probes == 8)
        #expect(abs(result.spreadMilliseconds - 0.6) < 1e-9)
        #expect(result.systemMilliseconds == 19 && abs((result.systemDifference ?? 0) - 4.1) < 1e-9)
    }

    @Test func sixOfEightAreEnoughAndFiveAreNot() {
        let six: [Double?] = [12.7, nil, 12.6, 12.8, nil, 12.7, 12.9, 12.7]
        #expect(LatencyLab.evaluate(roundTrips: six, levelDB: -30) == .accepted(LoopbackResult(milliseconds: 12.7, spreadMilliseconds: 0.3, found: 6)))
        let five: [Double?] = [12.7, nil, 12.6, nil, nil, 12.7, 12.9, 12.7]
        #expect(LatencyLab.evaluate(roundTrips: five, levelDB: -30) == .failed(.noisy), "a loud room")
        #expect(LatencyLab.evaluate(roundTrips: five, levelDB: -70) == .failed(.silent), "a quiet room: the clicks were not heard")
        #expect(LatencyLab.evaluate(roundTrips: Array(repeating: nil, count: 8), levelDB: nil) == .failed(.silent))
    }

    @Test func oneStrayProbeDoesNotSpoilAMeasurementButScatterDoes() {
        // A knock during probe 4: seven agree within 2 ms.
        let stray: [Double?] = [30.2, 30.4, 30.1, 41.9, 30.3, 30.2, 30.5, 30.3]
        guard case .accepted(let result) = LatencyLab.evaluate(roundTrips: stray, levelDB: -40) else { Issue.record("accepted"); return }
        #expect(result.found == 7 && result.milliseconds == 30.3)
        // Scattered over 14 ms: no six agree, the lab says the numbers jump (±7 ms).
        let scattered: [Double?] = [20, 22.5, 25, 27.5, 30, 32.5, 34, 33]
        #expect(LatencyLab.evaluate(roundTrips: scattered, levelDB: -40) == .failed(.spread(milliseconds: 14)))
        // Exactly 2 ms apart is still accepted; NaN and negative values never count.
        let edge: [Double?] = [10, 12, 11, 10.5, 11.5, 12, .nan, -3]
        #expect(LatencyLab.evaluate(roundTrips: edge, levelDB: -40) == .accepted(LoopbackResult(milliseconds: 11.3, spreadMilliseconds: 2, found: 6)))
    }

    @Test func roundTripsComeFromTheHostTimesAndTheLag() {
        let ticks = 24_000_000.0                          // 24 MHz host clock
        let input: UInt64 = 1_000_000_000
        let probes: [UInt64] = (0..<8).map { input + UInt64(0.35 * ticks) + UInt64($0) * UInt64(0.3 * ticks) }
        let rate = 48_000.0
        // Each probe heard 23 ms after it left: 0.35 s + i·0.3 s + 23 ms into the recording.
        let hits = (0..<8).map { index in LatencyProbeHit(lagFrames: (0.35 + 0.3 * Double(index) + 0.023) * rate, confidence: index == 5 ? 0.3 : 0.9) }
        let trips = LatencyLab.roundTrips(hits: hits, probeHostTimes: probes, inputFirstHostTime: input, rate: rate, hostTicksPerSecond: ticks)
        #expect(trips.count == 8 && trips[5] == nil, "an untrusted probe is left out")
        #expect(trips.compactMap { $0 }.allSatisfy { abs($0 - 23) < 0.01 })
        // A probe before the input started (host time after the input's first frame) still works.
        let early = LatencyLab.roundTrips(hits: [LatencyProbeHit(lagFrames: 0.010 * rate, confidence: 1)], probeHostTimes: [input + UInt64(0.002 * ticks)],
                                          inputFirstHostTime: input, rate: rate, hostTicksPerSecond: ticks)
        #expect(abs((early[0] ?? 0) - 8) < 0.01)
        #expect(LatencyLab.roundTrips(hits: hits, probeHostTimes: [], inputFirstHostTime: input, rate: rate, hostTicksPerSecond: ticks).allSatisfy { $0 == nil })
    }

    /// End to end through the C++ analysis: a synthetic loopback (the real probe, 31.4 ms late, with
    /// noise) is found, accepted and written into the calibration.
    @Test func aSimulatedLoopbackIsFoundAcceptedAndSaved() throws {
        let rate = 48_000.0
        let probe = LatencyLab.probeSignal(rate: rate)
        #expect(probe.count == 1920 && (probe.map { abs($0) }.max() ?? 0) <= 1)
        let interval = LatencyLab.intervalFrames(rate: rate)
        let delay = 0.0314 * rate
        var noise = [Float](repeating: 0, count: Int(LatencyLab.recordingSeconds() * rate))
        var seed: UInt64 = 7
        for index in noise.indices {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            noise[index] = Float(Int64(bitPattern: seed >> 1) % 2001 - 1000) / 1000 * 0.003
        }
        var recording = noise
        let lead = Int(LatencyLab.leadSeconds * rate)
        for probeIndex in 0..<LatencyLab.probes {
            let start = lead + probeIndex * interval + Int(delay)
            for (offset, sample) in probe.enumerated() where start + offset < recording.count { recording[start + offset] += sample * 0.08 }
        }
        let hits = LatencyLab.find(recording, rate: rate, intervalFrames: interval)
        #expect(hits.count == 8 && hits.allSatisfy { $0.confidence >= LatencyLab.minimumConfidence })
        let ticks = 1_000_000_000.0, input: UInt64 = 5_000_000_000
        let hosts = (0..<8).map { index in input + UInt64(Double(lead + index * interval) / rate * ticks) }
        let trips = LatencyLab.roundTrips(hits: hits, probeHostTimes: hosts, inputFirstHostTime: input, rate: rate, hostTicksPerSecond: ticks)
        let outcome = LatencyLab.evaluate(roundTrips: trips, levelDB: LatencyLab.levelDB(recording))
        guard case .accepted(let result) = outcome else { Issue.record("accepted: \(outcome)"); return }
        #expect(abs(result.milliseconds - 31.4) <= 0.1)
        var calibration: [String: Double] = ["Headphones": 9]
        var book = LatencyRouteBook()
        let when = Date(timeIntervalSince1970: 1_796_000_000)
        LatencyLab.save(result, routeKey: "Speaker", at: when, calibration: &calibration, book: &book)
        #expect(calibration == ["Headphones": 9, "Speaker": 31.4])
        #expect(book.records["Speaker"] == LatencyRouteRecord(milliseconds: 31.4, spreadMilliseconds: result.spreadMilliseconds, method: .loopback, measuredAt: when))
        // Only noise: nothing trusted, nothing to save.
        #expect(LatencyLab.find(noise, rate: rate, intervalFrames: interval).allSatisfy { $0.confidence < LatencyLab.minimumConfidence })
        #expect(LatencyLab.find([], rate: rate, intervalFrames: interval).isEmpty)
    }

    // MARK: Calibration

    @Test func theCalibrationIsWrittenToATenthOfAMillisecondWithinRange() {
        var calibration: [String: Double] = [:]
        #expect(RouteLatencyCalibration.write(23.14, routeKey: "Speaker", into: &calibration))
        #expect(calibration["Speaker"] == 23.1)
        #expect(!RouteLatencyCalibration.write(-1, routeKey: "Speaker", into: &calibration) && calibration["Speaker"] == 23.1)
        #expect(!RouteLatencyCalibration.write(501, routeKey: "Speaker", into: &calibration))
        #expect(!RouteLatencyCalibration.write(.infinity, routeKey: "Speaker", into: &calibration))
        #expect(!RouteLatencyCalibration.write(10, routeKey: "", into: &calibration))
        #expect(RouteLatencyCalibration.write(nil, routeKey: "Speaker", into: &calibration) && calibration.isEmpty)
        // What `Session.recordingLatency` and recorded pad hits read back from it.
        #expect(RouteLatencyCalibration.heardTick(960, milliseconds: 23.1, bpm: 120) == 960 - 44)
    }

    @Test func savedRoutesListEveryOutputSpeakerFirstAndResetForgetsOne() throws {
        var calibration: [String: Double] = ["USBAudio": 6, "Headphones": 9.2, "Speaker": 23, "LineOut": 8]
        var book = LatencyRouteBook()
        LatencyLab.saveTaps(9.2, spread: 1.5, routeKey: "Headphones", at: Date(timeIntervalSince1970: 0), calibration: &calibration, book: &book)
        let routes = LatencyLab.savedRoutes(calibration: calibration, book: book)
        #expect(routes.map(\.routeKey) == ["Speaker", "Headphones", "LineOut", "USBAudio"])
        #expect(routes.map(\.identifier) == ["latency.saved.speaker", "latency.saved.wired", "latency.saved.wired.lineout", "latency.saved.usb"])
        #expect(routes[1].record?.method == .taps && routes[0].record == nil, "a value tapped in before 60 shows without a record")
        LatencyLab.reset(routeKey: "Headphones", calibration: &calibration, book: &book)
        #expect(calibration["Headphones"] == nil && book.records.isEmpty)
        // The book survives a round trip and an unreadable one starts empty.
        book.records["Speaker"] = LatencyRouteRecord(milliseconds: 23, spreadMilliseconds: 0.6, method: .loopback, measuredAt: Date(timeIntervalSince1970: 100),
                                                     systemMilliseconds: 19, verifiedResidualMilliseconds: 0.8, ioBufferMilliseconds: 5.3)
        #expect(LatencyRouteBook.decode(book.encoded()) == book)
        #expect(LatencyRouteBook.decode(Data("nope".utf8)) == LatencyRouteBook() && LatencyRouteBook.decode(nil) == LatencyRouteBook())
    }

    // MARK: Bluetooth policy

    @Test func bluetoothAndAirPlayAreRefusedWithTheTypicalValue() {
        #expect(LatencyLab.policy(for: .bluetooth) == .refused(.bluetooth, typicalMilliseconds: 160))
        #expect(LatencyLab.policy(for: .airPlay) == .refused(.airPlay, typicalMilliseconds: 2000))
        for kind in [AudioRouteKind.speaker, .wired, .usb, .other] { #expect(LatencyLab.policy(for: kind) == .measure) }
        #expect(!LatencyLab.monitoringAllowed(.bluetooth) && !LatencyLab.monitoringAllowed(.airPlay) && LatencyLab.monitoringAllowed(.wired))
        #expect(LatencyLab.setup(for: .speaker) == .table && LatencyLab.setup(for: .wired) == .earbud && LatencyLab.setup(for: .usb) == .interface)
        #expect(AudioRouteAdvice.bluetoothLagMilliseconds == 150...250)
        for kind in AudioRouteKind.allCases where kind != .other {
            #expect(AudioRouteAdvice.kind(portTypes: [AudioRouteAdvice.portKey(kind)]) == kind, "\(kind) port key")
        }
        #expect(LatencyLabFailure.microphoneDenied.identifier == "mic" && LatencyLabFailure.spread(milliseconds: 3).identifier == "spread")
    }

    // MARK: Low-latency mode

    @Test func sixtyFourFramesOnIPhone13AndNewer() {
        #expect(LowLatency.frames(modelIdentifier: "iPhone14,5") == 64, "iPhone 13")
        #expect(LowLatency.frames(modelIdentifier: "iPhone14,6") == 64, "SE 3 (A15)")
        #expect(LowLatency.frames(modelIdentifier: "iPhone17,1") == 64)
        #expect(LowLatency.frames(modelIdentifier: "iPhone12,1") == 128, "iPhone 11")
        #expect(LowLatency.frames(modelIdentifier: "iPhone12,8") == 128, "SE 2")
        #expect(LowLatency.frames(modelIdentifier: "iPhone13,2") == 128, "iPhone 12")
        #expect(LowLatency.frames(modelIdentifier: "arm64") == 128 && LowLatency.frames(modelIdentifier: "iPhone") == 128)
        #expect(abs(LowLatency.bufferSeconds(frames: 128, rate: 48_000) - 0.002667) < 1e-6)
        #expect(LowLatency.bufferSeconds(frames: 64, rate: 0) == LowLatency.normalBuffer)
    }

    @Test func theGuardFallsBackOnFourOverrunsInTenSecondsOrTwoGaps() {
        var guarded = LowLatencyGuard()
        do { let tripped = guarded.observe(overBudget: 9, gaps: 9, at: 0); #expect(!tripped, "nothing happens while off") }
        guarded.engage(frames: 64)
        #expect(guarded.state == .engaged(frames: 64))
        do { let tripped = guarded.observe(overBudget: 2, gaps: 0, at: 1); #expect(!tripped) }
        do { let tripped = guarded.observe(overBudget: 1, gaps: 0, at: 5); #expect(!tripped, "three in ten seconds is still fine") }
        do { let tripped = guarded.observe(overBudget: 1, gaps: 0, at: 12); #expect(!tripped, "the first two have aged out") }
        do { let tripped = guarded.observe(overBudget: 2, gaps: 0, at: 14); #expect(tripped, "four within ten seconds") }
        #expect(guarded.state == .fellBack)
        guarded.engage(frames: 64)
        #expect(guarded.state == .fellBack, "a fallback stays until the musician turns the mode on again")
        guarded.rearm(); guarded.engage(frames: 128)
        do { let tripped = guarded.observe(overBudget: 0, gaps: 1, at: 20); #expect(!tripped) }
        do { let tripped = guarded.observe(overBudget: 0, gaps: 1, at: 40); #expect(tripped, "two gaps over half a buffer") }
        guarded.rearm(); guarded.engage(frames: 64); guarded.disengage()
        #expect(guarded.state == .off && !guarded.engaged)
    }

    // MARK: Touch → sound and verify

    @Test func touchToSoundReportsTheMedianAndTheNinetyFifthPercentile() throws {
        let latencies = [31.0, 29, 33, 30, 32, 31, 35, 28, 30, 31, 38, 30, 29, 31, 32, 30]
        var pairs = latencies.enumerated().map { index, ms in LatencyTapPair(contactSeconds: Double(index), soundSeconds: Double(index) + ms / 1000, confidence: 0.9) }
        pairs.append(LatencyTapPair(contactSeconds: 20, soundSeconds: 20.2, confidence: 0.2))       // untrusted
        pairs.append(LatencyTapPair(contactSeconds: 21, soundSeconds: 21.0005, confidence: 1))     // too close to be a pad
        let result = try #require(LatencyLab.touchToSound(pairs, engineMilliseconds: 6.2))
        #expect(result.taps == 16 && result.medianMilliseconds == 31 && result.engineMilliseconds == 6.2)
        #expect(abs(result.p95Milliseconds - (LatencyLab.percentile(latencies, 95) ?? 0)) < 0.06 && result.p95Milliseconds > 35)
        #expect(result.feel == .noticeable)
        #expect(TouchToSoundResult(medianMilliseconds: 12, p95Milliseconds: 15, taps: 16).feel == .instrument)
        #expect(TouchToSoundResult(medianMilliseconds: 52, p95Milliseconds: 60, taps: 16).feel == .slow)
        #expect(LatencyLab.touchToSound(Array(pairs.prefix(7))) == nil, "at least 8 taps")
        #expect(LatencyLab.engineMilliseconds(touchHostTimes: [100, 200, 300], triggerHostTimes: [6_100, 5_200, 7_300], hostTicksPerSecond: 1_000_000) == 6)
        #expect(LatencyLab.engineMilliseconds(touchHostTimes: [100], triggerHostTimes: [50], hostTicksPerSecond: 1_000_000) == nil)
    }

    @Test func verifyPassesWithinFiveMilliseconds() throws {
        let good = try #require(LatencyLab.verify(roundTrips: [24.1, 23.6, nil], saved: 23.1))
        #expect(good.passed && good.clicks == 2 && abs(good.residualMilliseconds - 0.8) < 1e-9)
        let late = try #require(LatencyLab.verify(roundTrips: [31, 31.4, 30.8], saved: 23.1))
        #expect(!late.passed && late.residualMilliseconds == 7.9)
        #expect(LatencyLab.verify(roundTrips: [24, nil, nil], saved: 23.1) == nil, "two clicks at least")
    }

    // MARK: Fixtures

    @Test func theLatencyFixturesDriveTheScreens() throws {
        let speaker = try #require(LatencyFixture("speaker-23"))
        #expect(speaker.route == .speaker && !speaker.renderOverload)
        guard case .accepted(let result) = speaker.outcome else { Issue.record("accepted"); return }
        #expect(result.milliseconds == 23 && result.found == 8 && result.systemMilliseconds == 19)
        #expect(LatencyFixture("wired-9")?.route == .wired)
        #expect(LatencyFixture("12.7")?.outcome == .accepted(LoopbackResult(milliseconds: 12.7, spreadMilliseconds: 0.8, found: 8, systemMilliseconds: 8.7)))
        #expect(LatencyFixture("12.7")?.route == nil)
        #expect(LatencyFixture("noisy")?.outcome == .failed(.noisy) && LatencyFixture("silent")?.outcome == .failed(.silent))
        #expect(LatencyFixture("spread")?.outcome == .failed(.spread(milliseconds: 14)))
        #expect(LatencyFixture("mic-denied")?.outcome == .failed(.microphoneDenied))
        #expect(LatencyFixture("xruns")?.renderOverload == true)
        #expect(LatencyFixture(nil) == nil && LatencyFixture("") == nil && LatencyFixture("banana") == nil)
        #expect(speaker.touch.medianMilliseconds == 31 && speaker.verify.passed)
        // The step-0 launch parser agrees on the number.
        #expect(Build60Launch(arguments: ["--latency-fixture=wired-9"]).latencyMilliseconds == 9)
    }

    // MARK: Strings

    /// Every key the lab, its controller, the low-latency mode, Settings, Jam and the route alert use
    /// through `LatencyCopy` is in `Latency.strings` or `Latency.stringsdict`, in RU and EN, and the
    /// plural forms carry Russian one/few/many.
    @Test func everyLatencyKeyIsTranslated() throws {
        let root = SoundRealismCompatibilityTests.repository
        func table(_ language: String) throws -> [String: String] {
            let url = root.appendingPathComponent("Resources/\(language).lproj/Latency.strings")
            return try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String])
        }
        func plurals(_ language: String) throws -> [String: [String: Any]] {
            let url = root.appendingPathComponent("Resources/\(language).lproj/Latency.stringsdict")
            return try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: [String: Any]])
        }
        let en = try table("en"), ru = try table("ru"), enPlurals = try plurals("en"), ruPlurals = try plurals("ru")
        #expect(Set(enPlurals.keys) == Set(ruPlurals.keys) && !ruPlurals.isEmpty)
        for (key, entry) in ruPlurals {
            let format = try #require(entry["NSStringLocalizedFormatKey"] as? String, "\(key)")
            let marker = try #require(format.range(of: "#@"), "\(key)")
            let variable = String(format[marker.upperBound...].prefix(while: { character in character != "@" }))
            let rules = try #require(entry[variable] as? [String: String], "\(key)")
            #expect(rules["one"] != nil && rules["few"] != nil && rules["many"] != nil, "\(key): Russian plural forms")
        }
        let sources = ["Features/LatencyLabView.swift", "AudioRuntime/LatencyLabController.swift", "AudioRuntime/LowLatencyMode.swift",
                       "Features/Editors.swift", "Features/JamView.swift", "App/StudioView.swift"]
        let call = try NSRegularExpression(pattern: #"LatencyCopy\.(text|format|count)\("((?:[^"\\]|\\.)*)""#)
        var used: Set<String> = []
        for path in sources {
            let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            for match in call.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                guard let range = Range(match.range(at: 2), in: source) else { continue }
                used.insert(source[range].replacingOccurrences(of: "\\\"", with: "\""))
            }
        }
        #expect(used.count > 50, "the scan finds the lab's copy")
        for key in used.sorted() {
            let inTables = en[key] != nil && ru[key] != nil
            let inPlurals = enPlurals[key] != nil && ruPlurals[key] != nil
            #expect(inTables || inPlurals, "missing Latency key: \(key)")
        }
        #expect(ru.keys.filter { !used.contains($0) }.sorted() == [], "no unused keys in Latency.strings")
    }
}
