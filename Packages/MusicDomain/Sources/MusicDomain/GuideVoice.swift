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
    /// 65 · "Guide vocal (sketch voice)": the guide sings as the song's vocal, in front of the band, with a vocal
    /// chain, room, a little delay and a double on the chorus (`GuideVoice.withGuideLane`). Nil = the quiet guide
    /// of 60; an absent key.
    public var leadVocal: Bool?
    public init(enabled: Bool = true, preset: GuideVoicePreset = .soft, high: Bool? = nil, leadVocal: Bool? = nil) {
        self.enabled = enabled; self.preset = preset; self.high = high; self.leadVocal = leadVocal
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
    /// 66 · The singer has a rest before the phrase to breathe in (`GuideVoice.breathRestSeconds`, or the track's
    /// first phrase): its render starts early enough for a breath (`GuideVoice.lead`).
    public var breathes = true
}

/// What the app has rendered: cache key → the take's id (the renderer registers each phrase it renders).
public protocol GuideVoiceCache: Sendable {
    func take(for key: String) -> UUID?
    /// 65 · The lexicon the renders were made with, so live playback finds English phrases under the same keys
    /// (the letter-to-sound fallback spells "la" and most words differently). Nil = none.
    var lexicon: EnglishLexicon? { get }
}

public extension GuideVoiceCache {
    var lexicon: EnglishLexicon? { nil }
}

public enum GuideVoice {
    /// The singer starts consonants up to 120 ms before a note and, 66, breathes in for up to 300 ms before that
    /// when the phrase follows a rest (`lg_sing_render` breathes into 0.3 s of silence before a note): renders of
    /// such phrases start this early.
    public static let leadSeconds = 0.5
    /// 66 · The lead of a phrase that follows the previous one with no rest to breathe in: room for its consonants.
    public static let tightLeadSeconds = 0.15
    /// 66 · A rest this long before a phrase gives the singer time to breathe in.
    public static let breathRestSeconds = 0.3
    public static let tailSeconds = 0.12

    /// 66 · Seconds a phrase's render starts before its first note.
    public static func lead(_ phrase: GuidePhrase) -> Double { phrase.breathes ? leadSeconds : tightLeadSeconds }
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
            let secondsPerTick = 60.0 / project.bpm / Double(ppq)
            var current: [NoteEvent] = []
            // 66: the end of the note before the current run (nil before the first): a phrase after a rest breathes.
            var endBefore: Int?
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
                let breathes = endBefore.map { Double(first.tick - $0) * secondsPerTick >= breathRestSeconds } ?? true
                result.append(GuidePhrase(track: track.id, startTick: first.tick, notes: rebased, syllables: sung, language: language, preset: preset,
                                          breathes: breathes))
            }
            for note in notes {
                if let last = current.last {
                    let gap = note.tick - (last.tick + last.duration)
                    let crossesPart = starts.contains { $0 > last.tick && $0 <= note.tick }
                    let tooLong = note.tick - (current.first?.tick ?? note.tick) >= maximumPhraseBars * barTicks
                    if gap >= phraseGap || crossesPart || tooLong {
                        flush()
                        endBefore = last.tick + last.duration
                    }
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
        if !phrase.breathes { text += "/tight" }
        for (note, syllable) in zip(phrase.notes, phrase.syllables) {
            text += "|\(note.tick),\(note.duration),\(note.pitch),\(note.velocity),\(String(describing: note.expression?.bend))"
            text += ":" + syllable.phones.map { "\($0.code.rawValue)\($0.soft ? "'" : "")\($0.role.rawValue)" }.joined(separator: ".")
        }
        return PackSHA256.hex(Data(text.utf8))
    }

    /// The notes and phones of a phrase as the synth takes them (seconds from the render start, which is
    /// `lead(phrase)` before the first note).
    public static func kernelInput(_ phrase: GuidePhrase, bpm: Double) -> (notes: [LGSingNote], phones: [LGSingPhone], seconds: Double) {
        let secondsPerTick = 60.0 / bpm / Double(ppq)
        let pairs = Array(zip(phrase.notes, phrase.syllables))
        let leadIn = lead(phrase)
        var notes: [LGSingNote] = [], phones: [LGSingPhone] = []
        var end = 0.0
        for (index, (note, syllable)) in pairs.enumerated() {
            let start = leadIn + Double(note.tick) * secondsPerTick
            var length = max(0.06, Double(note.duration) * secondsPerTick)
            // 65 · The synth never starts a consonant before the previous note ends, so legato "la la la" lost its
            // l's: a note now gives way to the next syllable's onset (at least 60 % of it stays). 66: exactly the
            // room the synth's onsets take (`lg_sing_onset_lead`), so they sound in full and nothing gaps.
            if index + 1 < pairs.count {
                let next = pairs[index + 1]
                let lead = onsetLead(next.1)
                if lead > 0 {
                    let room = leadIn + Double(next.0.tick) * secondsPerTick - lead - start
                    length = min(length, max(room, length * 0.6, 0.06))
                }
            }
            let first = Int32(phones.count)
            phones += syllable.phones.map(\.kernel)
            notes.append(LGSingNote(start: start, duration: length, pitch: Float(note.pitch), velocity: Float(note.velocity) / 127,
                                    bendCents: scoop(pairs, at: index), firstPhone: first, phoneCount: Int32(syllable.phones.count)))
            end = max(end, start + length)
        }
        return (notes, phones, end + tailSeconds)
    }

    /// 66 · Seconds the synth starts a syllable's onset consonants before its note: their natural lengths within
    /// 40–120 ms (`lg_sing_onset_lead`), 0 without onsets.
    static func onsetLead(_ syllable: SungSyllable) -> Double {
        let phones = syllable.phones.map(\.kernel)
        return phones.withUnsafeBufferPointer { lg_sing_onset_lead($0.baseAddress, Int32($0.count)) }
    }
    /// 65 · Cents below the note a sung note starts (the synth glides up over 80 ms): the first note of a phrase,
    /// and a long note after a leap up of a third or more. A note's own bend wins.
    public static let phraseScoopCents: Float = -35, leapScoopCents: Float = -25

    static func scoop(_ pairs: [(NoteEvent, SungSyllable)], at index: Int) -> Float {
        let note = pairs[index].0
        if let own = note.expression?.bend?.first?.cents { return Float(own) }
        guard !pairs[index].1.melisma else { return 0 }
        guard index > 0 else { return phraseScoopCents }
        let previous = pairs[index - 1].0
        if note.tick - (previous.tick + previous.duration) >= ppq { return phraseScoopCents }
        if note.pitch - previous.pitch >= 4 && note.duration >= ppq { return leapScoopCents }
        return 0
    }

    /// 65 · The voice a phrase is sung with: the vibrato's depth (18–30 cents) and rate and the noise seed vary
    /// from phrase to phrase (from its notes and syllables, so a cached take stays exact), so the guide does not
    /// wobble the same way on every note of the song. 66: the rate centres on 5.3–6.0 Hz and the synth lets it
    /// wander about ±0.4 Hz around that (singers' 5–6.5 Hz).
    public static func voice(_ phrase: GuidePhrase, bpm: Double) -> LGSingVoice {
        let seed = StableID.seed(cacheKey(phrase, bpm: bpm, rate: 0))
        let cents = 18 + Float(seed % 13), hz = 5.3 + Float((seed >> 8) % 8) / 10
        return LGSingVoice(preset: phrase.preset, level: -6, breath: 0.05, vibratoCents: cents, vibratoHz: hz, seed: UInt32(truncatingIfNeeded: seed >> 16) | 1)
    }

    /// One phrase through `lg_sing_render` (≈ 100× faster than real time), or nil when the synth refuses it.
    public static func render(_ phrase: GuidePhrase, bpm: Double, rate: Int) -> [Float]? {
        let input = kernelInput(phrase, bpm: bpm)
        guard !input.notes.isEmpty else { return nil }
        let frames = Int(input.seconds * Double(rate)) + rate / 10
        var out = [Float](repeating: 0, count: frames)
        var voice = voice(phrase, bpm: bpm)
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

    /// The melody tracks whose own notes go quiet in live playback because the guide sings them.
    public static func silencedTrackIndices(_ project: Project, cache: (any GuideVoiceCache)?) -> Set<Int> {
        guard let cache else { return [] }
        let rendered = Set(phrases(project, lexicon: cache.lexicon).filter { cache.take(for: cacheKey($0, bpm: project.bpm, rate: 48_000)) != nil }.map(\.track))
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

    /// Live playback's derived guide lanes (appended after the song's audio tracks): one per singing track with a
    /// rendered phrase, while the kernel has lanes. 65: each follows its melody track's fader (`faderOffsetDB`), pan,
    /// mute and solo, and a lead vocal (`GuideVoiceSettings.leadVocal`) sits in front: a vocal chain, the room and a
    /// little delay, phrases as loud as they are sung, and a wide artificial double on the chorus. Without a rendered
    /// phrase nothing changes.
    public static func withGuideLane(_ plan: AudioTrackKernel.Plan, project: Project, cache: (any GuideVoiceCache)?, lexicon: EnglishLexicon? = nil) -> AudioTrackKernel.Plan {
        guard let cache, !fallsBackToChoir(project) else { return plan }
        let secondsPerTick = 60.0 / project.bpm / Double(ppq)
        let soloed = project.tracks.contains(where: \.solo) || (project.audioTracks ?? []).contains(where: \.solo)
        let all = phrases(project, lexicon: lexicon ?? cache.lexicon)
        var result = plan
        for (index, track) in project.tracks.enumerated() where track.role == .melody && track.guideVoice?.enabled == true {
            guard result.lanes.count < AudioTrackEditing.kernelLanes else { break }
            let lane = result.lanes.count
            let lead = track.guideVoice?.leadVocal == true
            var clips: [AudioTrackEditing.KernelClip] = []
            for phrase in all where phrase.track == track.id {
                guard let id = cache.take(for: cacheKey(phrase, bpm: project.bpm, rate: 48_000)) else { continue }
                let input = kernelInput(phrase, bpm: project.bpm)
                let start = Double(phrase.startTick) - GuideVoice.lead(phrase) / secondsPerTick
                let end = start + input.seconds / secondsPerTick
                guard !coveredByVoice(project, startTick: phrase.startTick, endTick: Int(end)) else { continue }
                let offset = start < 0 ? -start * secondsPerTick : 0
                let gain = lead ? leadGain(phrase) : -3
                clips.append(AudioTrackEditing.KernelClip(lane: lane, assetID: id, startTick: max(0, start), endTick: end,
                                                          offset: offset, gain: gain, fadeIn: 0.005, fadeOut: 0.02))
                guard lead, doubles(phrase, in: project) else { continue }
                for side in [-1.0, 1.0] {
                    let seed = StableID.seed("guide-double|\(track.id.uuidString)|\(phrase.startTick)|\(side)")
                    clips.append(AudioTrackEditing.KernelClip(lane: lane, assetID: id, startTick: max(0, start), endTick: end, offset: offset,
                                                              gain: gain + doubleGainDB, fadeIn: 0.005, fadeOut: 0.02, pan: side * doubleWidth,
                                                              adtCents: doubleCents, adtDelayMs: doubleDelayMs * (side < 0 ? 1 : 0.8), seed: seed))
                }
            }
            guard !clips.isEmpty else { continue }
            result.clips += clips
            result.lanes.append(AudioTrackKernel.Lane(gainDB: Float(max(-60, min(6, track.gain + faderOffsetDB))), pan: Float(max(-1, min(1, track.pan))),
                                                      audible: !track.mute && (!soloed || track.solo), strip: lead ? leadStrip(project, track: index) : .dry))
        }
        return result
    }

    /// 65 · The guide lane's level from its track's fader. The synth sings every phrase to a −6 dBFS peak, with
    /// little crest: at the fader + 3 dB (the 60 lane) the voice measured 12–13 LU over a generated song's lead at
    /// its own fader. 7 dB under the fader, a lead vocal at `VocalTopline.gain` sits 2–3 LU over the band and well
    /// over the trimmed stand-in lead (`Build65GuideVocalTests.theVoiceSitsInFrontOfTheBand`), and the −9 dB guide
    /// of 60 a little under them.
    public static let faderOffsetDB = -7.0

    /// 65 · A lead vocal's double: two artificial copies at ±0.5, 10 dB under the voice, detuned and late.
    public static let doubleGainDB = -10.0, doubleWidth = 0.5, doubleCents = 9.0, doubleDelayMs = 16.0

    /// 65 · A lead-vocal phrase's clip gain: the synth sings every phrase to the same peak, so a phrase sung
    /// harder (the chorus) comes back up to 2 dB louder and a soft one up to 3 dB quieter than −3 dB.
    static func leadGain(_ phrase: GuidePhrase) -> Double {
        guard !phrase.notes.isEmpty else { return -3 }
        let mean = Double(phrase.notes.map(\.velocity).reduce(0, +)) / Double(phrase.notes.count)
        return -3 + max(-3, min(2, (mean - 90) * 0.12))
    }

    /// 65 · The chorus is doubled: a phrase starting in a part named or placed as a chorus.
    static func doubles(_ phrase: GuidePhrase, in project: Project) -> Bool {
        guard let index = project.sections.lastIndex(where: { $0.start <= phrase.startTick }) else { return false }
        return ArrangementDynamics.role(of: project.sections[index], index: index, count: project.sections.count) == .chorus
    }

    /// 65 · A lead vocal's strip: the Clean vocal chain (high-pass, de-esser, gentle compressor), the track's own
    /// room send or the studio room's vocal send (a little room when the song has none), a little delay; stereo,
    /// so the chorus double spreads.
    static func leadStrip(_ project: Project, track index: Int) -> AudioTrackKernel.Strip {
        let own = project.tracks[index].dynamics?.reverbSend ?? 0
        let room = own > 0 ? own : project.studioMix.map { $0.room.send(for: AudioTrackKind.vocal) } ?? StudioRoom.little.send(for: AudioTrackKind.vocal)
        return AudioTrackKernel.Strip(chain: VocalChainPreset.clean.chain, room: room, delay: 0.08, stereo: true)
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

    /// 65 · The app's live audio submit (`AudioController.submitAudio`) builds its own plan and takes and never
    /// reached `live`, so the guide singer was silent while its melody track went quiet: the plan with the guide
    /// lanes (before plans are compared, so a finished render resubmits).
    public func lane(_ plan: AudioTrackKernel.Plan, project: Project) -> AudioTrackKernel.Plan {
        lock.lock(); let cache = cacheValue, wrap = wrapValue; lock.unlock()
        guard let cache, wrap != nil, !GuideVoice.singingTracks(project).isEmpty else { return plan }
        return GuideVoice.withGuideLane(plan, project: project, cache: cache)
    }

    /// 65 · …and its submit: `takes` plus the guide renders the plan plays (a render forgotten meanwhile leaves
    /// its clip out, as a take still loading does).
    public func submit(_ plan: AudioTrackKernel.Plan, kernel: OpaquePointer, takes: [UUID: AudioKernelTake]) -> Bool {
        lock.lock(); let wrap = wrapValue; lock.unlock()
        let missing = Set(plan.clips.map(\.assetID)).subtracting(takes.keys)
        guard let wrap, !missing.isEmpty else { return AudioTrackKernel.submit(plan, kernel: kernel, takes: takes) }
        return wrap(AudioTakeLibrary()).withKernelTakes(missing) { guide in
            let all = takes.merging(guide) { own, _ in own }
            return AudioTrackKernel.submit(AudioTrackKernel.Plan(clips: plan.clips.filter { all[$0.assetID] != nil }, lanes: plan.lanes), kernel: kernel, takes: all)
        }
    }

    /// The melody tracks to keep quiet in live playback (the guide sings them); renders what is missing first.
    public func silenced(_ project: Project) -> Set<Int> {
        guard !GuideVoice.singingTracks(project).isEmpty else { return [] }
        lock.lock(); let cache = cacheValue, prepare = prepareValue; lock.unlock()
        prepare?(project)
        return GuideVoice.silencedTrackIndices(project, cache: cache)
    }
}
