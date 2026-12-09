import AudioDSP
import Foundation
import MusicDomain

/// 60 · Voice 2.0 (group G, architect A11.7, design §21.4): renders the guide singer's phrases off the main thread
/// and keeps them as in-memory takes for live playback. The key covers notes, syllables, voice, tempo and the
/// synth's version, so an edit re-renders only its phrase. Live playback's audio submit appends the derived guide
/// lane (`GuideVoice.withGuideLane`) and reads the takes through `takes(over:)`; exports leave the guide out by
/// default (manager decision), so their take source never needs these.
final class GuideVoiceRenderer: GuideVoiceCache, @unchecked Sendable {
    static let shared = GuideVoiceRenderer()
    static let rate = 48_000
    /// The English lexicon (`Resources/Voice/en-lexicon.txt`, a CMUdict subset), loaded once.
    static let lexicon: EnglishLexicon? = {
        guard let url = Bundle.main.url(forResource: "en-lexicon", withExtension: "txt", subdirectory: "Voice"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return EnglishLexicon(text: text)
    }()

    private let lock = NSLock()
    private var renders: [String: (id: UUID, samples: [Float])] = [:]
    private var pending: Set<String> = []
    private let queue = DispatchQueue(label: "com.alexgazin.LaGrilla.guide-voice", qos: .utility)

    func take(for key: String) -> UUID? {
        lock.lock(); defer { lock.unlock() }
        return renders[key]?.id
    }

    /// The same, awaited: true when any phrase was rendered. (Views use this form: an Xcode 26.3 IRGen crash hit
    /// a Bool callback converted inside a SwiftUI view file.)
    @discardableResult func prepare(_ project: Project) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            prepare(project) { rendered in continuation.resume(returning: rendered) }
        }
    }

    /// Renders every phrase of the song that is not cached yet; `done` runs on the main actor when any finished.
    func prepare(_ project: Project, done: @escaping @MainActor @Sendable (Bool) -> Void) {
        let phrases = GuideVoice.phrases(project, lexicon: Self.lexicon)
        let bpm = project.bpm
        var work: [(String, GuidePhrase)] = []
        lock.lock()
        for phrase in phrases {
            let key = GuideVoice.cacheKey(phrase, bpm: bpm, rate: Self.rate)
            if renders[key] == nil, !pending.contains(key) { pending.insert(key); work.append((key, phrase)) }
        }
        // Forget renders of phrases the song no longer has.
        let keep = Set(phrases.map { GuideVoice.cacheKey($0, bpm: bpm, rate: Self.rate) })
        renders = renders.filter { keep.contains($0.key) }
        lock.unlock()
        guard !work.isEmpty else { return }
        queue.async { [self] in
            var ok = true
            for (key, phrase) in work {
                let samples = Self.render(phrase, bpm: bpm)
                lock.lock()
                pending.remove(key)
                if let samples { renders[key] = (UUID(), samples) } else { ok = false }
                lock.unlock()
            }
            let finished = ok
            Task { @MainActor in done(finished) }
        }
    }

    /// One phrase through `lg_sing_render` (≈ 100× faster than real time).
    static func render(_ phrase: GuidePhrase, bpm: Double) -> [Float]? {
        let input = GuideVoice.kernelInput(phrase, bpm: bpm)
        let frames = Int(input.seconds * Double(rate)) + rate / 10
        var out = [Float](repeating: 0, count: frames)
        var voice = LGSingVoice(preset: phrase.preset, level: -6, breath: 0.05, vibratoCents: 22, vibratoHz: 5.2, seed: 60)
        let written = input.notes.withUnsafeBufferPointer { notes in
            input.phones.withUnsafeBufferPointer { phones in
                out.withUnsafeMutableBufferPointer { buffer in
                    lg_sing_render(&voice, notes.baseAddress, Int32(notes.count), phones.baseAddress, Int32(phones.count), Double(rate), buffer.baseAddress, Int32(buffer.count))
                }
            }
        }
        guard written > 0 else { return nil }
        return Array(out.prefix(Int(written)))
    }

    /// Live playback's take source: the song's own takes plus the guide renders.
    func takes(over base: any AudioTakeSource) -> any AudioTakeSource { GuideTakeSource(base: base, renderer: self) }

    fileprivate func samples(_ id: UUID) -> [Float]? {
        lock.lock(); defer { lock.unlock() }
        return renders.values.first { $0.id == id }?.samples
    }
}

private struct GuideTakeSource: AudioTakeSource, @unchecked Sendable {
    let base: any AudioTakeSource
    let renderer: GuideVoiceRenderer

    func withKernelTakes<T>(_ ids: Set<UUID>, _ body: ([UUID: AudioKernelTake]) throws -> T) rethrows -> T {
        var buffers: [UUID: OpaquePointer] = [:]
        defer { for buffer in buffers.values { lg_audio_release(buffer) } }
        for id in ids {
            guard let samples = renderer.samples(id), samples.count >= 2,
                  let buffer = samples.withUnsafeBufferPointer({ lg_audio_create($0.baseAddress, Int32(clamping: $0.count), Int32(GuideVoiceRenderer.rate)) }) else { continue }
            buffers[id] = buffer
        }
        return try base.withKernelTakes(ids.subtracting(buffers.keys)) { own in
            try body(own.merging(buffers.mapValues { AudioKernelTake.buffer($0) }) { first, _ in first })
        }
    }
}
