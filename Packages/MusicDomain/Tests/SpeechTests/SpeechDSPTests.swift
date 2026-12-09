import Testing
import Foundation
import SpeechDSP

/// 60 · Voice 2.0 (group G): the speech front end and the recognizer's model-free contract. The model itself is
/// never committed: `scripts/test_speech.sh` runs the recognizer tests with the cached model.
struct SpeechDSPTests {
    @Test func missingOrDamagedModelLoadsNothing() throws {
        var config = LGSpeechConfig(threads: 2, useGPU: 0)
        #expect(lg_speech_load("/nonexistent/ggml-base-q8_0.bin", &config) == nil)
        let junk = FileManager.default.temporaryDirectory.appendingPathComponent("lg-speech-junk-\(UUID().uuidString).bin")
        try Data("not a model".utf8).write(to: junk)
        defer { try? FileManager.default.removeItem(at: junk) }
        #expect(lg_speech_load(junk.path, &config) == nil)
        #expect(lg_speech_multilingual(nil) == 0)
    }

    @Test func silenceHallucinationsAreRecognised() {
        #expect(lg_speech_is_hallucination("Продолжение следует...") == 1)
        #expect(lg_speech_is_hallucination(" Thank you for watching!") == 1)
        #expect(lg_speech_is_hallucination("Субтитры сделал DimaTorzok") == 1)
        #expect(lg_speech_is_hallucination("♪ ♪") == 1)
        #expect(lg_speech_is_hallucination("темп 90") == 0)
        #expect(lg_speech_is_hallucination("louder drums") == 0)
        #expect(lg_speech_is_hallucination("") == 0)
    }

    @Test func resamplerKeepsATonesPitchAndLevel() {
        let rate = 48_000.0, seconds = 1.0
        let input = (0..<Int(rate * seconds)).map { Float(0.5 * sin(2 * Double.pi * 440 * Double($0) / rate)) }
        var output = [Float](repeating: 0, count: 17_000)
        let written = output.withUnsafeMutableBufferPointer { out in
            input.withUnsafeBufferPointer { lg_speech_resample($0.baseAddress, Int32($0.count), rate, out.baseAddress, Int32(out.count)) }
        }
        #expect(abs(Int(written) - 16_000) <= 2)
        let core = Array(output[2_000..<14_000])
        let rms = sqrt(core.map { Double($0 * $0) }.reduce(0, +) / Double(core.count))
        #expect(abs(rms - 0.5 / 2.0.squareRoot()) < 0.01, "Level kept: \(rms)")
        var crossings = 0
        for i in 1..<core.count where (core[i - 1] < 0) != (core[i] < 0) { crossings += 1 }
        #expect(abs(Double(crossings) / 2 / (Double(core.count) / 16_000) - 440) < 2, "Pitch kept")
    }

    @Test func frontEndFindsAnIsolatedBurstWithPausesAround() throws {
        let rate = 48_000.0
        guard let front = lg_front_create(rate, 8) else { Issue.record("no front end"); return }
        defer { lg_front_destroy(front) }
        // 1 s of quiet noise, 0.6 s of a voiced buzz, 1 s of quiet noise.
        var generator = SystemRandomNumberGenerator()
        func noise() -> Float { Float.random(in: -0.001...0.001, using: &generator) }
        var signal: [Float] = []
        for _ in 0..<Int(rate) { signal.append(noise()) }
        for i in 0..<Int(rate * 0.6) {
            let t = Double(i) / rate
            signal.append(Float(0.2 * (sin(2 * .pi * 150 * t) + 0.5 * sin(2 * .pi * 450 * t) + 0.25 * sin(2 * .pi * 900 * t))) + noise())
        }
        for _ in 0..<Int(rate) { signal.append(noise()) }
        var offset = 0
        while offset < signal.count {
            let count = min(480, signal.count - offset)
            _ = signal[offset..<(offset + count)].withUnsafeBufferPointer { lg_front_push(front, $0.baseAddress, nil, Int32(count)) }
            offset += count
        }
        var segments = [LGSpeechSegment](repeating: LGSpeechSegment(), count: 8)
        let found = Int(segments.withUnsafeMutableBufferPointer { lg_front_segments(front, $0.baseAddress, 8) })
        #expect(found == 1)
        guard found == 1 else { return }
        let segment = segments[0]
        #expect(segment.closed == 1)
        #expect(abs(segment.start - 1.0) < 0.15, "Onset at 1 s: \(segment.start)")
        #expect(abs(segment.end - 1.6) < 0.2, "End at 1.6 s: \(segment.end)")
        #expect(segment.quietBefore > 0.8 && segment.quietAfter > 0.7)
        #expect(segment.confidence > 0.5)
        var audio = [Float](repeating: 0, count: 16_000)
        let copied = audio.withUnsafeMutableBufferPointer { lg_front_audio(front, segment.start, segment.end, $0.baseAddress, 16_000) }
        #expect(abs(Int(copied) - Int((segment.end - segment.start) * 16_000)) <= 1)
        #expect(lg_front_level(front) < -40)
        var echo = LGEchoStats()
        #expect(lg_front_echo(front, &echo) == 0 && echo.converged == 0, "No echo canceller in 60")
    }
}
