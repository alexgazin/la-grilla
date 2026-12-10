import Foundation
import MusicDomain

// Kept apart from FactoryInstruments.swift so the sound-bank check (sound-bank-preview.yml), which builds
// FactoryInstruments.swift on macOS without the app, needs neither `Session` nor the recorded banks
// (`prepareStudioSound` in StudioInstruments.swift, which needs UIKit).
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
