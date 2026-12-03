import AudioDSP
import Foundation

// MARK: - 60 · The guide voice sings the words (group G, architect A11.7, design §21.4)
//
// When the guide melody has syllables, our formant synth (`lg_sing_render`, no AI, nobody's voice) sings them
// instead of the "oo" choir. Phrases render to cached takes (the key covers notes, syllables, voice and synth
// version) that play on a derived guide lane during live playback; the melody track's own notes go quiet there.
// The guide is not exported by default (manager decision), and it goes quiet where a vocal take covers its bars.

public enum GuideVoicePreset: String, Codable, CaseIterable, Sendable {
    case soft, bright
    public var titleKey: String { self == .soft ? "Guide · soft" : "Guide · bright" }
}

/// `Track.guideVoice` (melody tracks only): nil = the 59 behaviour (the "oo" choir pad or the track's sound).
public struct GuideVoiceSettings: Codable, Equatable, Sendable {
    /// "The guide voice sings the words" (design `song.guide-voice`).
    public var enabled: Bool
    public var preset: GuideVoicePreset
    /// A high voice; nil = chosen from the melody's range.
    public var high: Bool?
    public init(enabled: Bool = true, preset: GuideVoicePreset = .soft, high: Bool? = nil) {
        self.enabled = enabled; self.preset = preset; self.high = high
    }
}

/// One phrase the singer renders: notes from the phrase start with their syllables.
public struct GuidePhrase: Equatable, Sendable {
    public var track: UUID
    /// Song tick of the phrase's first note.
    public var startTick: Int
    /// Notes with ticks from `startTick`.
    public var notes: [NoteEvent]
    public var syllables: [SungSyllable]
    public var language: VoiceLanguage
    public var preset: Int32
}

/// What the app has rendered: cache key → the take's id (the renderer registers each phrase it renders).
public protocol GuideVoiceCache: Sendable {
    func take(for key: String) -> UUID?
}

public enum GuideVoice {
    /// The singer starts consonants up to 120 ms before a note; renders start this early.
    public static let leadSeconds = 0.15
    public static let tailSeconds = 0.12
    /// A gap this long (or a part boundary) ends a phrase.
    public static let phraseGap = barTicks / 2
    public static let maximumPhraseBars = 8

    /// The melody tracks whose guide sings words now.
    public static func singingTracks(_ project: Project) -> [Track] {
        project.tracks.filter { $0.role == .melody && $0.guideVoice?.enabled == true }
    }

    /// The phrases of every singing track: runs of notes with syllables, split at long gaps and part starts.
    public static func phrases(_ project: Project, lexicon: EnglishLexicon?) -> [GuidePhrase] {
        var result: [GuidePhrase] = []
        for track in singingTracks(project) {
            let notes = melodyNotes(project, track: track)
            guard !notes.isEmpty else { continue }
            let starts = Set(project.sections.map(\.start))
            var current: [NoteEvent] = []
            func flush() {
                defer { current = [] }
                guard let first = current.first else { return }
                let pieces = current.map { $0.syllable ?? "_" }
                guard pieces.contains(where: { $0 != "_" }) else { return }
                let text = pieces.joined(separator: " ")
                guard let language = G2P.language(of: text) else { return }
                let sung = G2P.syllables(pieces, lexicon: lexicon)
                guard sung.count == current.count else { return }
                let rebased = current.map { note -> NoteEvent in var copy = note; copy.tick -= first.tick; return copy }
                let settings = track.guideVoice ?? GuideVoiceSettings()
                let mean = Double(current.map(\.pitch).reduce(0, +)) / Double(current.count)
                let high = settings.high ?? (mean >= 64)
                let preset = Int32((high ? 2 : 0) + (settings.preset == .bright ? 1 : 0))
                result.append(GuidePhrase(track: track.id, startTick: first.tick, notes: rebased, syllables: sung, language: language, preset: preset))
            }
            for note in notes {
                if let last = current.last {
                    let gap = note.tick - (last.tick + last.duration)
                    let crossesPart = starts.contains { $0 > last.tick && $0 <= note.tick }
                    let tooLong = note.tick - (current.first?.tick ?? note.tick) >= maximumPhraseBars * barTicks
                    if gap >= phraseGap || crossesPart || tooLong { flush() }
                }
                current.append(note)
            }
            flush()
        }
        return result
    }

    /// The melody track's notes on the song timeline (clip offsets applied, muted clips left out).
    static func melodyNotes(_ project: Project, track: Track) -> [NoteEvent] {
        var out: [NoteEvent] = []
        for clip in track.clips where clip.muted != true {
            guard let pattern = project.patterns.first(where: { $0.id == clip.patternID }) else { continue }
            for note in pattern.notes ?? [] where note.tick >= clip.offset && note.tick < clip.offset + clip.length {
                var copy = note
                copy.tick = note.tick - clip.offset + clip.start
                out.append(copy)
            }
        }
        return out.sorted { $0.tick < $1.tick }
    }

    /// The cache key of a phrase rendered at a tempo and rate: notes, syllables, voice and synth version.
    public static func cacheKey(_ phrase: GuidePhrase, bpm: Double, rate: Int) -> String {
        var text = "guide/v\(lg_sing_version())/\(phrase.preset)/\(rate)/\(String(format: "%.4f", bpm))/\(phrase.language.rawValue)"
        for (note, syllable) in zip(phrase.notes, phrase.syllables) {
            text += "|\(note.tick),\(note.duration),\(note.pitch),\(note.velocity),\(String(describing: note.expression?.bend))"
            text += ":" + syllable.phones.map { "\($0.code.rawValue)\($0.soft ? "'" : "")\($0.role.rawValue)" }.joined(separator: ".")
        }
        return PackSHA256.hex(Data(text.utf8))
    }

    /// The notes and phones of a phrase as the synth takes them (seconds from the render start, which is
    /// `leadSeconds` before the first note).
    public static func kernelInput(_ phrase: GuidePhrase, bpm: Double) -> (notes: [LGSingNote], phones: [LGSingPhone], seconds: Double) {
        let secondsPerTick = 60.0 / bpm / Double(ppq)
        var notes: [LGSingNote] = [], phones: [LGSingPhone] = []
        var end = 0.0
        for (note, syllable) in zip(phrase.notes, phrase.syllables) {
            let start = leadSeconds + Double(note.tick) * secondsPerTick
            let length = max(0.06, Double(note.duration) * secondsPerTick)
            let first = Int32(phones.count)
            phones += syllable.phones.map(\.kernel)
            let bend = Float(note.expression?.bend?.first?.cents ?? 0)
            notes.append(LGSingNote(start: start, duration: length, pitch: Float(note.pitch), velocity: Float(note.velocity) / 127,
                                    bendCents: bend, firstPhone: first, phoneCount: Int32(syllable.phones.count)))
            end = max(end, start + length)
        }
        return (notes, phones, end + tailSeconds)
    }

    /// The melody tracks whose own notes go quiet in live playback because the guide sings them.
    public static func silencedTrackIndices(_ project: Project, cache: (any GuideVoiceCache)?) -> Set<Int> {
        guard let cache else { return [] }
        let rendered = Set(phrases(project, lexicon: nil).filter { cache.take(for: cacheKey($0, bpm: project.bpm, rate: 48_000)) != nil }.map(\.track))
        return Set(project.tracks.enumerated().filter { rendered.contains($0.element.id) }.map(\.offset))
    }

    /// Whether the guide must fall back to the "oo" choir: no free lane with 8 audio tracks in use.
    public static func fallsBackToChoir(_ project: Project) -> Bool {
        (project.audioTracks ?? []).count >= AudioTrackEditing.kernelLanes
    }

    /// Bars a vocal take covers: the guide is muted there ("The guide is muted where your voice is").
    static func coveredByVoice(_ project: Project, startTick: Int, endTick: Int) -> Bool {
        for track in project.audioTracks ?? [] where track.kind == .vocal && !track.mute {
            for clip in track.clips where clip.start < endTick {
                let end = Int(clip.end(bpm: project.bpm))
                if end > startTick { return true }
            }
        }
        return false
    }

    /// Live playback's derived guide lane (appended after the song's audio tracks), or nil when nothing renders.
    public static func withGuideLane(_ plan: AudioTrackKernel.Plan, project: Project, cache: (any GuideVoiceCache)?, lexicon: EnglishLexicon? = nil) -> AudioTrackKernel.Plan {
        guard let cache, !fallsBackToChoir(project), plan.lanes.count < AudioTrackEditing.kernelLanes else { return plan }
        let lane = plan.lanes.count
        let secondsPerTick = 60.0 / project.bpm / Double(ppq)
        var clips: [AudioTrackEditing.KernelClip] = []
        for phrase in phrases(project, lexicon: lexicon) {
            guard let id = cache.take(for: cacheKey(phrase, bpm: project.bpm, rate: 48_000)) else { continue }
            let input = kernelInput(phrase, bpm: project.bpm)
            let start = Double(phrase.startTick) - leadSeconds / secondsPerTick
            let end = start + input.seconds / secondsPerTick
            guard !coveredByVoice(project, startTick: phrase.startTick, endTick: Int(end)) else { continue }
            clips.append(AudioTrackEditing.KernelClip(lane: lane, assetID: id, startTick: max(0, start), endTick: end,
                                                      offset: start < 0 ? -start * secondsPerTick : 0, gain: -3, fadeIn: 0.005, fadeOut: 0.02))
        }
        guard !clips.isEmpty else { return plan }
        return AudioTrackKernel.Plan(clips: plan.clips + clips, lanes: plan.lanes + [AudioTrackKernel.Lane(gainDB: -6, pan: 0, audible: true)])
    }
}

/// 60 · The app's live guide renders, reached from live playback's audio submit (`AudioTrackKernel`) and note submit
/// (`AudioController`). The app registers its renderer once; with nothing registered (tests, exports) nothing changes.
public final class GuideVoiceLive: @unchecked Sendable {
    public static let shared = GuideVoiceLive()
    private let lock = NSLock()
    private var cacheValue: (any GuideVoiceCache)?
    private var wrapValue: (@Sendable (any AudioTakeSource) -> any AudioTakeSource)?
    private var prepareValue: (@Sendable (Project) -> Void)?

    /// Registers the renderer: its cache, the take source that adds its renders, and how to render missing phrases.
    public func register(cache: any GuideVoiceCache, takes: @escaping @Sendable (any AudioTakeSource) -> any AudioTakeSource,
                         prepare: @escaping @Sendable (Project) -> Void) {
        lock.lock(); defer { lock.unlock() }
        cacheValue = cache; wrapValue = takes; prepareValue = prepare
    }

    public var cache: (any GuideVoiceCache)? { lock.lock(); defer { lock.unlock() }; return cacheValue }

    /// Live playback: the plan with the guide lane, and the takes with the guide renders.
    public func live(_ plan: AudioTrackKernel.Plan, project: Project, takes: any AudioTakeSource) -> (AudioTrackKernel.Plan, any AudioTakeSource) {
        lock.lock(); let cache = cacheValue, wrap = wrapValue; lock.unlock()
        guard let cache, let wrap, !GuideVoice.singingTracks(project).isEmpty else { return (plan, takes) }
        return (GuideVoice.withGuideLane(plan, project: project, cache: cache), wrap(takes))
    }

    /// The melody tracks to keep quiet in live playback (the guide sings them); renders what is missing first.
    public func silenced(_ project: Project) -> Set<Int> {
        guard !GuideVoice.singingTracks(project).isEmpty else { return [] }
        lock.lock(); let cache = cacheValue, prepare = prepareValue; lock.unlock()
        prepare?(project)
        return GuideVoice.silencedTrackIndices(project, cache: cache)
    }
}
