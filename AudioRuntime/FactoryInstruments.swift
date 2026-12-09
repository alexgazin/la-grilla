import Foundation
import MusicDomain

enum FactoryInstrument: String, CaseIterable, Identifiable, Sendable {
    case piano
    case nylonGuitar = "nylon-guitar"
    /// 58 · Recorded studio sounds with velocity layers (LGS2). A track keeps the v1 recording
    /// (`studio.fallbackInstrument`) in `instrumentSample` and names the studio sound in
    /// `Track.studioSound`.
    case pianoStudio = "piano-v2"
    case steelGuitar = "steel-guitar"
    /// 58 · The handpan of its own, modeled on this iPhone (`HandpanVoice`).
    case handpan

    case flute, bansuri, gong, ambientPad
    case electricPiano = "electric-piano"
    case marimba, vibraphone, organ
    case altoSax = "alto-sax", tenorSax = "tenor-sax", sopranoSax = "soprano-sax", baritoneSax = "baritone-sax"
    /// Beat machine synths: 808s and basses, then leads, keys and pads (rendered on the device).
    case sub808 = "synth-808-sub", punch808 = "synth-808-punch", dirty808 = "synth-808-dirty", logDrum = "synth-log-drum"
    case reeseBass = "synth-reese-bass", acidBass = "synth-acid-bass", fingerBass = "synth-finger-bass", squareBass = "synth-square-bass"
    case supersaw = "synth-supersaw", synthPluck = "synth-synth-pluck", bellKeys = "synth-bell-keys", lofiKeys = "synth-lofi-keys"
    case synthBrass = "synth-synth-brass", stringPad = "synth-string-pad", choirPad = "synth-choir-pad", chipLead = "synth-chip-lead"
    /// 55 · Eighties FM and analog classics (rendered on the device, no samples).
    case fmEPiano = "synth-fm-epiano", fmSlapBass = "synth-fm-slap-bass", fmSolidBass = "synth-fm-solid-bass", fmTubularBells = "synth-fm-tubular-bells"
    case fmMarimba = "synth-fm-marimba", fmBrass = "synth-fm-brass", fmGlassPad = "synth-fm-glass-pad"
    case analogBass = "synth-analog-bass", pulseBass = "synth-pulse-bass", analogLead = "synth-analog-lead", chorusPad = "synth-chorus-pad"

    /// The on-device synth behind this instrument, if it is one.
    var synth: FactorySynth? { rawValue.hasPrefix("synth-") ? FactorySynth(rawValue: String(rawValue.dropFirst(6))) : nil }

    var artwork: String {
        switch self {
        case .ambientPad: "instrument-ambient-pad"
        case .pianoStudio: "instrument-piano"
        default: saxVoice == nil ? "instrument-" + id : "instrument-sax"
        }
    }

    private var saxVoice: ReedVoice? {
        switch self {
        case .altoSax: ReedVoice(formant:1180,brightness:0.66,breath:0.024,vibrato:0.55,attack:0.038)
        case .tenorSax: ReedVoice(formant:820,brightness:0.50,breath:0.052,vibrato:0.69,attack:0.060)
        case .sopranoSax: ReedVoice(formant:1700,brightness:0.76,breath:0.017,vibrato:0.43,attack:0.028)
        case .baritoneSax: ReedVoice(formant:610,brightness:0.57,breath:0.032,vibrato:0.34,attack:0.075)
        default:nil
        }
    }

    var isRecorded: Bool { family == .recorded }

    /// 58 · The sound bank's sections: recordings, models of acoustic instruments rendered on this
    /// iPhone, and synths.
    enum Family: String, CaseIterable, Sendable {
        case recorded, modeled, synth
        /// English title; the app localizes it.
        var title: String {
            switch self {
            case .recorded: "Recorded"
            case .modeled: "Modeled on this iPhone"
            case .synth: "Synth"
            }
        }
    }

    var family: Family {
        switch self {
        case .piano, .nylonGuitar, .pianoStudio, .steelGuitar: .recorded
        case .ambientPad: .synth
        default: synth == nil ? .modeled : .synth
        }
    }

    /// 58 · The studio sound behind this instrument, if it is one.
    var studio: StudioSound? { StudioSound(rawValue: rawValue) }

    init?(studio: StudioSound) { self.init(rawValue: studio.rawValue) }

    /// Shown in lists: a studio sound only once its recording is in the app and the kernel plays it.
    var isListed: Bool { studio.map(StudioInstruments.isAvailable) ?? true }

    static var listed: [FactoryInstrument] { allCases.filter(\.isListed) }

    /// True when `track` plays this instrument: a studio sound by its id, any other by the name of
    /// the track's instrument (and then only while no known studio sound replaces it).
    func plays(on track: Track) -> Bool {
        if let studio { return track.studioSound == studio.rawValue }
        // 59: any catalog instrument on the track replaces its fallback recording.
        guard InstrumentCatalog.entry(track.studioSound) == nil else { return false }
        return matches(name: track.instrumentSample?.name)
    }

    /// The factory instrument `track` plays, if any.
    static func current(on track: Track) -> FactoryInstrument? {
        if let studio = track.studioSound.flatMap(StudioSound.init(rawValue:)) { return FactoryInstrument(studio: studio) }
        guard InstrumentCatalog.entry(track.studioSound) == nil else { return nil }
        return allCases.first { $0.studio == nil && $0.matches(name: track.instrumentSample?.name) }
    }

    /// 59 · The browser family this instrument sits in. Ids the catalog also knows (the 58 studio
    /// sounds, or a recorded version under the same id) are listed from the catalog instead.
    var libraryFamily: InstrumentFamily {
        if synth != nil || self == .ambientPad { return .synth }
        switch self {
        case .piano, .pianoStudio, .electricPiano, .organ: return .keys
        case .nylonGuitar, .steelGuitar: return .guitar
        case .flute, .altoSax, .tenorSax, .sopranoSax, .baritoneSax: return .woodwinds
        case .marimba, .vibraphone: return .mallets
        case .handpan, .bansuri, .gong: return .world
        default: return .synth
        }
    }

    /// 59 · The tracks it suits: 808s and synth basses play bass lines, everything else chords and melodies.
    var libraryRoles: Set<TrackRole> {
        if let synth, synth.family == .bass { return [.bass] }
        return [.harmony, .melody]
    }

    /// 59 · Listed in the browser as itself (not shadowed by a catalog entry with its id).
    var isBrowsable: Bool { isListed && InstrumentCatalog.entry(rawValue) == nil }

    /// 58 · The badge under the name: «Запись · 3 слоя · 2,6 МБ», «Модель · 0 МБ», «Синтез · 0 МБ».
    var badge: String {
        switch family {
        case .recorded:
            if let studio, let manifest = StudioInstruments.manifest(studio) {
                return String(format: NSLocalizedString("Recording · 3 layers · %@ MB", comment: "Sound badge"), StudioInstruments.megabytes(manifest.bytes))
            }
            return String(format: NSLocalizedString("Recording · %@ MB", comment: "Sound badge"), StudioInstruments.megabytes(Self.bundledBytes[self] ?? 0))
        case .modeled: return NSLocalizedString("Model · 0 MB", comment: "Sound badge")
        case .synth: return NSLocalizedString("Synth · 0 MB", comment: "Sound badge")
        }
    }

    /// Sizes of the bundled v1 recordings, read once.
    private static let bundledBytes: [FactoryInstrument: Int] = Dictionary(uniqueKeysWithValues: [FactoryInstrument.piano, .nylonGuitar].map { instrument in
        let url = StudioInstruments.folder?.appendingPathComponent(instrument.rawValue).appendingPathExtension("lgpcm")
        return (instrument, (url.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }) ?? 0)
    })

    var id: String { rawValue }

    private var nameKey: String {
        if let synth { return synth.title }
        return switch self {
        case .piano: "Acoustic piano"
        case .nylonGuitar: "Nylon guitar"
        case .pianoStudio: "Studio piano"
        case .steelGuitar: "Acoustic guitar"
        case .handpan: HandpanVoice.title
        case .flute: "Synth flute"
        case .bansuri: "Bansuri"
        case .gong: "Gong"
        case .ambientPad: "Ambient pad"
        case .electricPiano: "Electric piano"
        case .marimba: "Marimba"
        case .vibraphone: "Vibraphone"
        case .organ: "Drawbar organ"
        case .altoSax: "Alto sax"
        case .tenorSax: "Tenor sax"
        case .sopranoSax: "Soprano sax"
        case .baritoneSax: "Baritone sax"
        default: rawValue
        }
    }

    var displayName: String { NSLocalizedString(nameKey, comment: "Studio instrument") }

    private static let persistedNames: [Self: Set<String>] = {
        let catalogs = ["en", "ru"].compactMap { language in
            Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
        }
        return Dictionary(uniqueKeysWithValues: allCases.map { instrument in
            let names = catalogs.map { $0.localizedString(forKey: instrument.nameKey, value: nil, table: nil) }
            return (instrument, Set(names + [instrument.nameKey]))
        })
    }()

    func matches(name: String?) -> Bool {
        guard let name else { return false }
        return Self.persistedNames[self]?.contains(name) == true
    }

}

@MainActor extension Session {
    /// 59 · Puts a catalog instrument on a track in one edit (one Undo): the fallback recording or
    /// synth goes into `instrumentSample` and the id into `studioSound`.
    /// 63 · The edit lands first and never waits for the recorded bank: a bank decoded before joins
    /// at once, any other is decoded by the song's loader (`sync` → `prepareInstruments`) and comes in
    /// at the next bar, the track badge saying "Getting ready…" meanwhile. A bank that does not open
    /// leaves the instrument chosen with its similar built-in sound (the badge says "stand-in"); it
    /// never takes the musician's choice back. (Until 63 Use waited for the decode behind two slots
    /// shared with the whole song, and a bank that did not open kept the browser on an error.)
    func assignCatalogInstrument(_ entry: InstrumentEntry, trackID: UUID, projectID: UUID, revision: Int) async throws {
        let sound = try await SoundBankLibrary.shared.prepareCatalogInstrument(entry)
        try Task.checkCancellation()
        if let bank = InstrumentBankCache.shared.bank(entry.id) { audio.samples.insertStudio(bank) }
        // Chosen again: a bank that failed earlier in this session gets another try.
        InstrumentLibrary.shared.retryLoading(entry.id)
        try await assignSounds([(nil, sound)], trackID: trackID, projectID: projectID, revision: revision)
    }

    /// 59 · Puts a kit on the drum track in one edit: a recorded kit (catalog id in `studioSound`,
    /// its genre's built-in kit on the pads as the fallback) or a built-in kit. Pads with the
    /// musician's own samples keep them unless `replaceOwn`.
    func assignKit(recorded entry: InstrumentEntry?, builtIn: FactoryDrumKit?, replaceOwn: Bool, trackID: UUID, projectID: UUID, revision: Int) async throws {
        guard let track = project.tracks.first(where: { $0.id == trackID }), track.role == .drums else { throw SampleError.stale }
        let fallback = builtIn ?? entry.flatMap { FactoryDrumKit(rawValue: $0.fallback) } ?? .pocket
        let own = replaceOwn ? [] : Set(track.studioKitOwnPads ?? [])
        let pads = try await DrumSamplePreparation.shared.kit(fallback).filter { change in change.pad.map { pad in !own.contains(pad) } ?? false }
        try Task.checkCancellation()
        // 63: as for an instrument, the kit lands without waiting for its recorded bank (decoded by
        // the song's loader, in from the next bar).
        if let entry {
            if let bank = InstrumentBankCache.shared.bank(entry.id) { audio.samples.insertStudio(bank) }
            InstrumentLibrary.shared.retryLoading(entry.id)
        }
        let ownPads: [Int]? = entry == nil || own.isEmpty ? nil : own.sorted()
        try await assignSounds(pads, trackID: trackID, projectID: projectID, revision: revision,
                               kit: KitAssignment(id: entry?.id, ownPads: ownPads))
    }

    /// 58 · Puts a factory instrument on a track in one edit (one Undo). A studio sound's bank is
    /// built first and joins the live library, so the next submit plays it; when it cannot be
    /// opened nothing changes and the error says the previous sound plays.
    func assignFactoryInstrument(_ instrument: FactoryInstrument, trackID: UUID, projectID: UUID, revision: Int) async throws {
        let sound = try await SoundBankLibrary.shared.prepareFactoryInstrument(instrument)
        if let id = sound.studioSound {
            let bank = try await SoundBankLibrary.shared.prepareStudioSound(id)
            try Task.checkCancellation()
            audio.samples.insertStudio(bank)
        }
        try Task.checkCancellation()
        try await assignSounds([(nil, sound)], trackID: trackID, projectID: projectID, revision: revision)
    }
}

extension SoundBankLibrary {
    func prepareTrackDraft(brief: TrackBrief, name: String, sourcePrompt: String = "") throws -> PreparedTrackDraft {
        let directory = Bundle.main.resourceURL?.appendingPathComponent("FactoryInstruments", isDirectory: true)
        return try PreparedTrackDraft.make(brief: brief, name: name, factoryDirectory: directory, sourcePrompt: sourcePrompt)
    }

    private struct FactoryManifest: Decodable {
        struct Instrument: Decodable { let sha256: String }
        let guitar: Instrument
    }

    func prepareFactoryInstrument(_ instrument: FactoryInstrument, directory: URL? = nil) throws -> PreparedSound {
        let factoryDirectory = directory ?? Bundle.main.resourceURL?.appendingPathComponent("FactoryInstruments", isDirectory: true)
        // 58: a studio sound is assigned as its v1 recording plus the studio id; the caller builds
        // the bank (`prepareStudioSound`) before the edit.
        if let studio = instrument.studio, let fallback = FactoryInstrument(rawValue: studio.fallbackInstrument) {
            var sound = try prepareFactoryInstrument(fallback, directory: directory)
            sound.studioSound = studio.rawValue
            return sound
        }
        if instrument == .handpan {
            return try PreparedSound(name: instrument.displayName, instrumentData: HandpanVoice.instrumentData(), ringsOut: true)
        }
        if let timbre = ArrangerTimbre(rawValue: instrument.rawValue) {
            return try PreparedSound(name: instrument.displayName, instrumentData: timbre.sampleData(factoryDirectory: factoryDirectory), ringsOut: timbre == .gong)
        }
        if let synth = instrument.synth {
            return try PreparedSound(name: instrument.displayName, kind: .instrument, pcm: synth.pcm())
        }
        if !instrument.isRecorded {
            return try PreparedSound(name: instrument.displayName, kind: .instrument, pcm: instrument.synthesize())
        }
        guard let root = factoryDirectory else {
            throw SampleError.unavailable
        }
        let manifest = try JSONDecoder().decode(FactoryManifest.self, from: Data(contentsOf: root.appendingPathComponent("manifest.json")))
        let record = manifest.guitar
        let url = root.appendingPathComponent(instrument.rawValue).appendingPathExtension("lgpcm")
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let sound = try PreparedSound(name: instrument.displayName, instrumentData: data)
        guard sound.asset.sha256 == record.sha256 else { throw SampleError.invalid }
        return sound
    }

    /// 59 · A catalog instrument as a track sound: its fallback (a v1 recording or an on-device
    /// synth, `entry.fallback`) in `instrumentSample`, the catalog id in `studioSound`.
    func prepareCatalogInstrument(_ entry: InstrumentEntry) throws -> PreparedSound {
        let fallback = FactoryInstrument(rawValue: entry.fallback) ?? FactoryInstrument(rawValue: "synth-" + entry.fallback) ?? .piano
        var sound = try prepareFactoryInstrument(fallback)
        sound.studioSound = entry.id
        return sound
    }

    /// 59 · A short example of a catalog instrument rendered on this iPhone with its real bank, for
    /// instruments the app has no bundled preview clip of.
    func auditionCatalogInstrument(_ entry: InstrumentEntry) async throws -> URL {
        let prepared = try prepareCatalogInstrument(entry)
        var project = Project.demo(), library = SampleLibrary()
        let harmony = project.tracks[0].id
        project = try TrackSoundPreview.project(from: project, trackID: harmony, palette: .classic)
        project.tracks[0].instrumentSample = prepared.asset
        library.insert(try PreparedSampleBank(asset: prepared.asset, data: prepared.data))
        library.insertStudio(try prepareStudioSound(entry.id))
        project.tracks[0].studioSound = entry.id
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        let settings = WAVSettings(sampleRate: 48_000, bitDepth: 16, tailSeconds: 0, dither: false)
        _ = try await OfflineRenderer.render(project, to: path, settings: settings, isolatedTrack: harmony, samples: library)
        return path
    }

    func auditionFactoryInstrument(_ instrument: FactoryInstrument) async throws -> URL {
        let prepared = try prepareFactoryInstrument(instrument)
        var project = Project.demo(), library = SampleLibrary()
        let harmony = project.tracks[0].id
        project = try TrackSoundPreview.project(from: project, trackID: harmony, palette: .classic)
        project.tracks[0].instrumentSample = prepared.asset
        library.insert(try PreparedSampleBank(asset: prepared.asset, data: prepared.data))
        if let id = prepared.studioSound {
            // 58: a studio sound is heard as itself or not at all (never its v1 in its place).
            library.insertStudio(try prepareStudioSound(id))
            project.tracks[0].studioSound = id
        }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("wav")
        let settings = WAVSettings(sampleRate: 48_000, bitDepth: 16, tailSeconds: 0, dither: false)
        _ = try await OfflineRenderer.render(project, to: path, settings: settings, isolatedTrack: harmony, samples: library)
        return path
    }
}

private extension FactoryInstrument {
    func synthesize() throws -> SamplePCM {
        let rate = 32_000
        let zones = try stride(from: 36, through: 96, by: 6).map { pitch in
            try Task.checkCancellation()
            let frequency = 440 * pow(2.0, Double(pitch - 69) / 12)
            // Whole cycles at both ends of the organ loop keep held chords seamless.
            let cycles = Int(frequency.rounded())
            let periodFrames = Int((Double(rate * cycles) / frequency).rounded())
            let length = periodFrames * 2
            let reed = saxVoice
            let weights = reed?.weights(frequency:frequency,rate:rate) ?? []
            var noise = UInt32(pitch + 1)
            var previousNoise = 0.0
            var pcm = [Int16]()
            pcm.reserveCapacity(length)
            for frame in 0..<length {
                let t = Double(frame) / Double(rate)
                let phase = 2 * Double.pi * Double(frame * cycles) / Double(periodFrames)
                let sample: Double
                switch self {
                case .electricPiano:
                    let tine = 2.3 * exp(-4 * t) * sin(phase * 2)
                    sample = exp(-1.8 * t) * sin(phase + tine)
                case .marimba:
                    sample = 0.85 * exp(-3.8 * t) * sin(phase) + 0.36 * exp(-15 * t) * sin(phase * 4)
                case .vibraphone:
                    let metal = sin(phase) + 0.3 * exp(-6 * t) * sin(phase * 3.99)
                    sample = exp(-1.6 * t) * (0.83 + 0.17 * cos(2 * .pi * 5.4 * t)) * metal
                case .organ:
                    sample = 0.59 * sin(phase) + 0.27 * sin(2 * phase) + 0.14 * sin(3 * phase)
                case .altoSax, .tenorSax, .sopranoSax, .baritoneSax:
                    guard let reed else { throw SampleError.invalid }
                    // Periodic vibrato and whole cycles give the sustain loop a matching reed phase.
                    let vibrato = sin(2 * .pi * 5 * Double(frame) / Double(periodFrames))
                    let angle = phase + reed.vibrato * vibrato * min(1,t*3)
                    let c = 2 * cos(angle)
                    var previous=0.0, harmonic=sin(angle), tone=0.0
                    for weight in weights {
                        tone += weight * harmonic
                        (previous,harmonic)=(harmonic,c*harmonic-previous)
                    }
                    noise = noise &* 1664525 &+ 1013904223
                    let white = Double(noise)/Double(UInt32.max) * 2 - 1
                    let air = (white-previousNoise) * reed.breath * (0.4+exp(-22*t))
                    previousNoise=white
                    sample = (tone+air) * (1-exp(-t/reed.attack))
                default:
                    throw SampleError.invalid
                }
                let attack = min(1, t * 350)
                let tail = self == .organ || reed != nil ? 1 : min(1, Double(length - frame - 1) / 400)
                pcm.append(Int16(clamping: Int((sample * attack * tail * 9500).rounded())))
            }
            return SamplePCM.Zone(pitch: pitch, samples: pcm, loopStart: self == .organ || reed != nil ? periodFrames : 0)
        }
        return SamplePCM(rate: rate, zones: zones)
    }
}

/// Band-limited reed excitation shaped by two bore resonances.
private struct ReedVoice {
    let formant:Double, brightness:Double, breath:Double, vibrato:Double, attack:Double
    func weights(frequency:Double,rate:Int)->[Double] {
        let count=max(1,min(16,Int(Double(rate)*0.45/frequency)))
        let values=(1...count).map { n -> Double in
            let f=Double(n)*frequency
            let body=exp(-pow(log2(f/formant)/0.8,2))
            let edge=exp(-pow(log2(f/(formant*2.5))/0.63,2))
            return (0.52+1.5*body+brightness*edge)/pow(Double(n),1.46-brightness*0.5)
        }
        let norm=values.reduce(0,+)
        return values.map{1.5*$0/norm}
    }
}
