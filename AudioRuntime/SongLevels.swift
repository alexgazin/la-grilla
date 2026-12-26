import Foundation
import MusicDomain

/// 84 · The levels of a song that was just written (`AutoLevels`), worked out while it is being looked at, so «Listen» plays what
/// Apply writes. Until 84 the parts' balance and the master came about two minutes after Apply: the draft was some 20 dB quieter
/// than the song it became, with another balance, and the song grew louder while it was played.
@MainActor @Observable final class SongLevels {
    /// Off under the interface tests, which tap Listen and Apply as soon as they see them (`--levels` turns it on).
    static let on = !Luz.uiTesting || ProcessInfo.processInfo.arguments.contains("--levels")
    /// As long as a tap waits for the levels, seconds; then the song plays or is applied as it was written.
    static let patience = 20.0

    /// The song is being measured: its levels are a few seconds away.
    private(set) var measuring = false
    /// The song that is measured, without the last song's automatic master.
    @ObservationIgnored private var song: Project?
    @ObservationIgnored private var levels: AutoLevels.Levels?
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Starts on `candidate`; the same song again changes nothing. `words`: the request, for the genre's balance. `holding`: tracks
    /// whose faders stay (`ClaudeBacking.Result.held`). `samples`: what the preview plays, when it is not the open song's library.
    func measure(_ candidate: Project, words: String, holding: Set<UUID> = [], samples: SampleLibrary? = nil, in session: Session) {
        guard Self.on else { return }
        let fresh = Self.fresh(candidate)
        if song == fresh { return }
        cancel()
        guard AutoMaster.wants(fresh) else { return }
        song = fresh
        measuring = true
        let base = samples ?? session.audio.samples, takes = session.audio.takeSource
        task = Task { @MainActor [weak self] in
            let library = await Self.library(for: fresh, base: base)
            guard !Task.isCancelled else { return }
            let found = try? await AutoLevels.measure(fresh, words: words, holding: holding, samples: library, takes: takes)
            guard !Task.isCancelled, let self else { return }
            self.levels = found
            self.measuring = false
        }
    }

    func cancel() {
        task?.cancel(); task = nil
        song = nil; levels = nil; measuring = false
    }

    /// `candidate` as Apply writes it: with its levels, or as it is while they are not known. `mastered: false` for a song that a voice is
    /// recorded over next: the parts' balance only.
    func levelled(_ candidate: Project, mastered: Bool = true) -> Project {
        guard let song else { return candidate }
        // Without the last song's automatic master, which was made for other parts: its own then follows (`autoMaster`).
        guard let levels else { return Self.fresh(candidate) }
        var result = Self.fresh(candidate)
        return AutoLevels.apply(levels, measured: song, to: &result, mastered: mastered) ? result : candidate
    }

    /// The same, after waiting for the levels.
    func ready(_ candidate: Project) async -> Project {
        await wait()
        return levelled(candidate)
    }

    func wait() async {
        let deadline = Date().addingTimeInterval(Self.patience)
        while measuring, !Task.isCancelled, Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// The track builder's sketch with its levels, or as it is when they take longer than `patience`.
    static func levelled(_ draft: PreparedTrackDraft, words: String) async -> PreparedTrackDraft {
        guard on else { return draft }
        return await limited(patience) {
            let samples = await library(for: draft.project, base: draft.samples)
            return try? await draft.levelled(words: words, samples: samples)
        } ?? draft
    }

    /// As long as a new song waits for its levels or its recordings, seconds. The simulator of the interface tests is slower than a phone.
    private static let beginning = Luz.uiTesting ? 60.0 : 5.0

    /// Music the app writes on a new song (a template, a track in a minute) with its levels. Until 84 it played as it was written, near
    /// −31 LUFS: some 18 dB quieter than a song of the assistant's. `samples`: the pads it brings. As it was written when the levels take
    /// too long. The song keeps its revision: `saved` is the one it is first stored with.
    static func begun(_ song: Project, words: String, samples: SampleLibrary = SampleLibrary(), saved revision: Int) async -> Project {
        guard on else { return song }
        return await limited(beginning) {
            let sounds = await library(for: song, base: samples)
            guard !Task.isCancelled, let levels = try? await AutoLevels.measure(song, words: words, samples: sounds) else { return nil }
            var result = song
            return AutoLevels.apply(levels, measured: song, to: &result, revision: revision) ? result : nil
        } ?? song
    }

    /// Decodes the recordings `song` plays, so its first sound is theirs.
    static func decoded(for song: Project, base: SampleLibrary) async {
        _ = await limited(beginning) { await library(for: song, base: base) }
    }

    /// `work`, or nil when it takes longer than `seconds` or whoever waits for it is cancelled.
    private static func limited<Value: Sendable>(_ seconds: Double, _ work: @escaping @MainActor () async -> Value?) async -> Value? {
        let task = Task { @MainActor in await work() }
        let limit = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            task.cancel()
        }
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        limit.cancel()
        return result
    }

    /// `candidate` without the master of the song it was written over: that one was made for other parts.
    private static func fresh(_ candidate: Project) -> Project {
        var result = candidate
        AutoMaster.forget(&result)
        return result
    }

    /// Everything the song plays: `base` and the recorded instruments its tracks name, decoded when they are not yet.
    static func library(for song: Project, base: SampleLibrary) async -> SampleLibrary {
        var samples = base
        let availability = InstrumentLibrary.shared.availability
        let wanted = Set(song.tracks.compactMap(\.studioSound)).filter { InstrumentCatalog.entry($0) != nil }
        for id in wanted.sorted() where !samples.studioSounds.contains(id) {
            guard !Task.isCancelled else { break }
            if let loaded = try? await InstrumentLoader.shared.load(id, availability: availability) { samples.insertStudio(loaded.bank) }
        }
        return samples
    }

    // MARK: A sound that comes later

    /// A song as it was written and as its levels left it. `held`: the tracks whose faders the musician had set.
    fileprivate struct Applied {
        let written: Project
        let levelled: Project
        let held: Set<UUID>
    }

    /// The last song that got its levels: an instrument that arrives from its pack is measured again.
    private static var applied: Applied?

    /// Remembers the levels `project` was applied with (`candidate`: as it was written).
    static func remember(_ candidate: Project, as project: Project, holding held: Set<UUID> = []) {
        applied = Applied(written: fresh(candidate), levelled: project, held: held)
    }

    /// Measures `song`, the open one with an instrument that came from its pack; nil when its faders are not the automatic ones any more.
    static func again(_ song: Project, words: String, in session: Session) async -> Later? {
        guard on, let applied, let written = AutoLevels.written(song, levelled: applied.levelled, before: applied.written) else { return nil }
        let library = await library(for: written, base: session.audio.samples)
        guard let levels = try? await AutoLevels.measure(written, words: words, holding: applied.held, samples: library, takes: session.audio.takeSource) else { return nil }
        return Later(applied: applied, measured: written, levels: levels)
    }

    /// The levels of a song whose instrument came later.
    @MainActor struct Later {
        private let applied: Applied
        private let measured: Project
        private let levels: AutoLevels.Levels

        fileprivate init(applied: Applied, measured: Project, levels: AutoLevels.Levels) {
            self.applied = applied; self.measured = measured; self.levels = levels
        }

        /// The song as it was measured, before its levels, and the tracks whose faders stay.
        var written: Project { measured }
        var held: Set<UUID> { applied.held }

        /// `project` with them, or as it is when somebody has mixed it meanwhile.
        func levelled(_ project: Project) -> Project {
            guard var next = AutoLevels.written(project, levelled: applied.levelled, before: applied.written),
                  AutoLevels.apply(levels, measured: measured, to: &next) else { return project }
            return next
        }
    }
}

extension Session {
    /// 84 · The app may change the song by itself now: nothing plays that would jump, and no sheet, take or preview stands on the song as
    /// it is (an answer of Claude's is made for one state of it and would be lost).
    var quietForAnAutomaticEdit: Bool {
        !audio.playing && !harmonyPreview && !recording && !armed && !performance.contextActive && sheet == nil
    }

    /// 67 · Levels a song that was applied without them (`AutoMaster.wants`: they were not ready in time). 84: in seconds instead of
    /// minutes, at a quiet moment, and as part of the Apply it belongs to: one Undo takes both back.
    func autoMaster(words: String = "", holding held: Set<UUID> = []) {
        guard SongLevels.on, AutoMaster.wants(project) else { return }
        let song = project
        runtimeTrace("levels.later")
        Task { @MainActor [self] in
            let library = await SongLevels.library(for: song, base: audio.samples)
            guard let levels = try? await AutoLevels.measure(song, words: words, holding: held, samples: library, takes: audio.takeSource) else { runtimeTrace("levels.none"); return }
            runtimeTrace("levels.measured quiet=\(quietForAnAutomaticEdit)")
            while !quietForAnAutomaticEdit {
                try? await Task.sleep(for: .milliseconds(500))
                guard project.id == song.id, AutoMaster.wants(project) else { return }
            }
            var next = project
            guard AutoLevels.apply(levels, measured: song, to: &next) else { runtimeTrace("levels.refused"); return }
            let revision = project.revision
            automaticEdit(joining: revision == song.revision) { _ = AutoLevels.apply(levels, measured: song, to: &$0) }
            quickTrackLevelled(from: revision)
            SongLevels.remember(song, as: project, holding: held)
        }
    }

    /// 68 · The packs of the instruments Claude chose download now; each track that plays a recorded
    /// stand-in meanwhile gets its chosen instrument back once the pack plays (one Undo step, and only
    /// where the musician has not changed the track). Checked for up to half an hour.
    func upgradeWhenDownloaded(_ upgrades: [PackUpgrade], words: String = "") {
        guard !upgrades.isEmpty else { return }
        PackManager.shared.download(Array(Set(upgrades.map(\.packID))).sorted())
        Task { @MainActor [self] in
            var pending = upgrades
            for _ in 0..<360 where !pending.isEmpty {
                try? await Task.sleep(for: .seconds(5))
                let playing = PackManager.shared.instrumentAvailability.playingPacks
                let ready = pending.filter { playing.contains($0.packID) }
                // 84: not over an open sheet (Claude's answer in it would be lost), a take or a preview: a little later then.
                guard !ready.isEmpty, takesAnUpgrade else { continue }
                var probe = project
                guard !PackUpgrade.apply(ready, playing: playing, to: &probe).isEmpty else {
                    pending.removeAll { playing.contains($0.packID) }
                    continue
                }
                // 84: the recording is as loud as it is, not as its stand-in was.
                let later = await SongLevels.again(probe, words: words, in: self)
                guard takesAnUpgrade else { continue }
                pending.removeAll { playing.contains($0.packID) }
                var changed = project
                guard !PackUpgrade.apply(ready, playing: playing, to: &changed).isEmpty else { continue }
                let plain = changed
                changed = later?.levelled(changed) ?? changed
                edit { $0 = changed }
                if let later, changed != plain { SongLevels.remember(later.written, as: project, holding: later.held) }
                showToast(NSLocalizedString("The instruments Claude chose are downloaded and play now", comment: "AI composer"))
            }
        }
    }

    private var takesAnUpgrade: Bool { !harmonyPreview && !recording && !armed && !performance.contextActive && sheet == nil }
}
