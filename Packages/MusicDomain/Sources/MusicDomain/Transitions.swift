import Foundation

/// 57 · How a part leads into the next one, at its last beats: a drum fill, a stop (the band
/// drops out), a crash on the next downbeat, a filter sweep. Rendered by `Compiler`, so
/// playback, export and previews agree; the notes you wrote stay as they are.
public struct SectionTransition: Codable, Equatable, Hashable, Sendable {
    public enum Fill: String, Codable, CaseIterable, Sendable { case snare, toms, roll, riser }
    public enum Stop: String, Codable, CaseIterable, Sendable { case all, band, drums }
    public enum Sweep: String, Codable, CaseIterable, Sendable { case up, down }
    public var fill: Fill?
    /// How many beats at the end of the part the fill or stop takes (1–8).
    public var beats: Int?
    public var stop: Stop?
    /// A crash on the first beat of the next part.
    public var crash: Bool?
    public var sweep: Sweep?
    /// 65: the band grows louder over the window (a crescendo; a soft cymbal roll when drums play
    /// there). Acoustic and orchestral parts lead in this way instead of a drum fill.
    public var swell: Bool?
    /// 65: the bass plays two pickup notes in the last beat that step into the next part's first note.
    public var pickup: Bool?

    public init(fill: Fill? = nil, beats: Int? = nil, stop: Stop? = nil, crash: Bool? = nil, sweep: Sweep? = nil, swell: Bool? = nil, pickup: Bool? = nil) {
        self.fill = fill; self.beats = beats; self.stop = stop; self.crash = crash; self.sweep = sweep
        self.swell = swell; self.pickup = pickup
    }
    public var window: Int { min(8, max(1, beats ?? 2)) }
    public var isEmpty: Bool { fill == nil && stop == nil && crash != true && sweep == nil && swell != true && pickup != true }
    public var stored: SectionTransition? { isEmpty ? nil : self }

    public func validate(sectionBeats: Int) throws {
        guard !isEmpty, (1...8).contains(beats ?? 2), (beats ?? 2) <= max(1, sectionBeats) else { throw MusicError.invalidProject }
    }

    /// Short English label: "Fill · crash", "Stop", "Sweep down"; the app localizes the parts.
    public var summary: String {
        var parts: [String] = []
        if let fill { parts.append(fill == .riser ? "Riser" : "Fill") }
        if stop != nil { parts.append("Stop") }
        if crash == true { parts.append("Crash") }
        if let sweep { parts.append(sweep == .up ? "Sweep up" : "Sweep down") }
        if swell == true { parts.append("Swell") }
        if pickup == true { parts.append("Pickup") }
        return parts.joined(separator: " · ")
    }

    /// 66 · The summary in the app's language, part by part; 65's swell and pickup read the WholeSong
    /// table (Localizable.strings is frozen).
    public var localizedSummary: String {
        summary.components(separatedBy: " · ").map { part in
            switch part {
            case "Swell": WholeSongStrings.t("Swell")
            case "Pickup": WholeSongStrings.t("Pickup")
            default: NSLocalizedString(part, comment: "Transition")
            }
        }.joined(separator: " · ")
    }
}

public enum TransitionRender {
    static let beat = barTicks / 4

    /// Applies every part's transition to compiled notes (absolute ticks).
    public static func apply(_ notes: [CompiledNote], project: Project) -> [CompiledNote] {
        let parts = project.sections.enumerated().filter { $0.element.transition != nil }
        guard !parts.isEmpty else { return notes }
        guard let drums = project.tracks.firstIndex(where: { $0.role == .drums }) else {
            // 65: a song without drums still swells and plays its pickups.
            var result = notes
            for (index, section) in parts { if let transition = section.transition { result = lead(result, transition, index: index, project: project, drums: nil) } }
            return result
        }
        var result = notes
        for (index, section) in parts {
            guard let transition = section.transition else { continue }
            let end = section.start + section.length
            let start = max(section.start, end - transition.window * beat)
            if let stop = transition.stop {
                result = result.compactMap { note in
                    let isDrum = note.track == drums
                    let isBand = !isDrum && project.tracks.indices.contains(note.track) && project.tracks[note.track].role != .melody
                    let silenced = stop == .all ? (isDrum || isBand) : stop == .drums ? isDrum : isBand
                    guard silenced else { return note }
                    if note.tick >= start && note.tick < end { return isDrum && note.tick == start && note.pad == 0 && stop != .all ? note : nil }
                    if note.tick < start && note.tick + note.duration > start { var cut = note; cut.duration = start - note.tick; return cut }
                    return note
                }
            }
            // 60: a part whose drummer plays no fills (`SessionPlayers.fills` none) keeps its stop and crash only.
            if let fill = transition.fill, transition.stop != .all, transition.stop != .drums, section.backing?.players?.fills?.amount != FillAmount.none {
                result.removeAll { $0.track == drums && $0.pad >= 0 && $0.tick >= start && $0.tick < end && !($0.pad == 0 && $0.tick == start) }
                result += fillHits(fill, start: start, end: end, track: drums, project: project)
            }
            // 64: on a recorded kit without a crash, the kit's nearest pad (`RecordedKits.padMap`).
            let crash = RecordedKits.padMap(for: project.tracks[drums])[9]
            if transition.crash == true, index + 1 < project.sections.count, !project.tracks[drums].isPadMuted(9),
               !result.contains(where: { $0.track == drums && ($0.pad == 9 || $0.pad == crash) && $0.tick == end }) {
                // 65: a lighter crash after a groove played softly (swing, a brush ballad, a minimal beat).
                let soft = GrooveLibrary.feel(at: section.start, in: project)?.isSoft == true
                result.append(CompiledNote(tick: end, duration: 120, pitch: Compiler.drumMap[crash], velocity: soft ? 92 : 108, track: drums, pad: crash, instrument: 1))
            }
            result = lead(result, transition, index: index, project: project, drums: drums)
        }
        return result
    }

    /// 65 · A swell and a bass pickup at the end of part `index` (the new transition kinds).
    static func lead(_ notes: [CompiledNote], _ transition: SectionTransition, index: Int, project: Project, drums: Int?) -> [CompiledNote] {
        guard transition.swell == true || transition.pickup == true else { return notes }
        let section = project.sections[index]
        let end = section.start + section.length
        let start = max(section.start, end - transition.window * beat)
        var result = notes
        if transition.swell == true {
            // A crescendo: pitched notes that start in the window grow from about 70% to full and a little over.
            let span = Double(max(1, end - start))
            for i in result.indices where result[i].pad < 0 && result[i].tick >= start && result[i].tick < end {
                let scale = 0.7 + 0.4 * Double(result[i].tick - start) / span
                result[i].velocity = min(127, max(1, Int((Double(result[i].velocity) * scale).rounded())))
            }
            // Where the drums play in the window (and the drummer plays fills), a soft cymbal roll grows with it.
            if let drums, transition.fill == nil, transition.stop != .all, transition.stop != .drums,
               section.backing?.players?.fills?.amount != FillAmount.none, !project.tracks[drums].isPadMuted(10),
               result.contains(where: { $0.track == drums && $0.pad >= 0 && $0.tick >= start && $0.tick < end }) {
                let pad = RecordedKits.padMap(for: project.tracks[drums])[10]
                for tick in stride(from: start, to: end, by: 120) where !result.contains(where: { $0.track == drums && $0.pad == pad && $0.tick == tick }) {
                    let velocity = 24 + Int(70 * Double(tick - start) / span)
                    result.append(CompiledNote(tick: tick, duration: 120, pitch: Compiler.drumMap[pad], velocity: velocity, track: drums, pad: pad, instrument: 1))
                }
            }
        }
        if transition.pickup == true, index + 1 < project.sections.count,
           let bass = project.tracks.firstIndex(where: { $0.role == .bass }), !project.tracks[bass].mute,
           let target = result.filter({ $0.track == bass && $0.tick >= end && $0.tick < end + beat }).min(by: { $0.tick == $1.tick ? $0.pitch < $1.pitch : $0.tick < $1.tick })?.pitch {
            // Two eighths a whole and a half step under the next part's first bass note.
            let pickupStart = end - beat
            result = result.compactMap { note in
                guard note.track == bass else { return note }
                if note.tick >= pickupStart && note.tick < end { return nil }
                if note.tick < pickupStart && note.tick + note.duration > pickupStart { var cut = note; cut.duration = pickupStart - note.tick; return cut }
                return note
            }
            // Notes in this part move with its key change later, so the steps aim at the next part's key.
            let shift = (project.sections[index + 1].transpose ?? 0) - (section.transpose ?? 0)
            // 84: from above where the bass has no string below.
            let steps: [Int] = target + shift - 2 < (Compiler.bassFloor(project.tracks[bass]) ?? 0) ? [2, 1] : [-2, -1]
            for (step, offset) in steps.enumerated() {
                result.append(CompiledNote(tick: pickupStart + step * beat / 2, duration: beat / 2 - 20, pitch: min(127, max(0, target + shift + offset)),
                                           velocity: 84 + 8 * step, track: bass, instrument: 2))
            }
        }
        return result
    }

    /// A drum fill over [start, end): snare sixteenths, falling toms, a roll that speeds up, or
    /// a hat riser that gets louder.
    static func fillHits(_ fill: SectionTransition.Fill, start: Int, end: Int, track: Int, project: Project) -> [CompiledNote] {
        var hits: [CompiledNote] = []
        let span = end - start
        // 64: a fill plays pads the recorded kit has (`RecordedKits.padMap`): toms on the cajón are its edge and bass.
        let kitPad = RecordedKits.padMap(for: project.tracks[track])
        func hit(_ tick: Int, _ pad: Int, _ velocity: Int) {
            guard !project.tracks[track].isPadMuted(pad) else { return }
            hits.append(CompiledNote(tick: tick, duration: 120, pitch: Compiler.drumMap[kitPad[pad]], velocity: min(127, max(1, velocity)), track: track, pad: kitPad[pad], instrument: 1))
        }
        // 65: after a groove of the library, the fill plays in its feel (`GrooveLibrary.fill`):
        // triplets on a swing, a 3-3-2 tom ostinato on a broken beat, hat rolls on half-time.
        if let feel = GrooveLibrary.feel(at: start, in: project), let shaped = GrooveLibrary.fill(fill, feel: feel, start: start, end: end) {
            for note in shaped { hit(note.tick, note.pad, note.velocity) }
            return hits
        }
        switch fill {
        case .snare:
            for tick in stride(from: start, to: end, by: 240) { hit(tick, 1, 70 + 40 * (tick - start) / max(1, span)) }
        case .toms:
            let pads = [8, 7, 6]
            for (step, tick) in stride(from: start, to: end, by: 240).enumerated() { hit(tick, pads[min(2, step * 3 / max(1, span / 240))], 84 + 30 * (tick - start) / max(1, span)) }
        case .roll:
            var tick = start, gap = 480
            while tick < end { hit(tick, 1, 60 + 60 * (tick - start) / max(1, span)); gap = max(60, gap * 3 / 4); tick += gap }
        case .riser:
            for tick in stride(from: start, to: end, by: 120) { hit(tick, 2, 30 + 90 * (tick - start) / max(1, span)) }
        }
        return hits
    }

    /// The master filter ramps a transition's sweep adds over its window.
    public static func sweeps(_ project: Project) -> [(start: Int, end: Int, from: Double, to: Double)] {
        project.sections.compactMap { section in
            guard let sweep = section.transition?.sweep, section.filterSweep == nil else { return nil }
            let end = section.start + section.length, start = max(section.start, end - (section.transition?.window ?? 2) * beat)
            return sweep == .up ? (start, end, 0, 0.6) : (start, end, 0, -0.8)
        }
    }
}

/// Where transitions usually go: a fill and crash into a chorus, a stop before a bridge, a
/// sweep down into an outro, a riser out of an intro.
public enum TransitionAdvisor {
    public static func suggest(_ project: Project) -> [(sectionID: UUID, transition: SectionTransition)] {
        var result: [(UUID, SectionTransition)] = []
        for (index, section) in project.sections.enumerated() where index + 1 < project.sections.count && section.transition == nil {
            let next = RulesBackingComposer.role(of: project.sections[index + 1].name)
            let here = RulesBackingComposer.role(of: section.name)
            let transition: SectionTransition
            switch (here, next) {
            case (.intro, _): transition = SectionTransition(fill: .riser, beats: 4, crash: true)
            case (_, .chorus): transition = SectionTransition(fill: .snare, beats: 2, crash: true)
            case (_, .bridge): transition = SectionTransition(beats: 2, stop: .band)
            case (_, .outro): transition = SectionTransition(beats: 4, sweep: .down)
            default: transition = SectionTransition(fill: .toms, beats: 1, crash: true)
            }
            result.append((section.id, transition))
        }
        return result
    }

    /// Adds the suggested transitions to every part that has none. Returns how many were added.
    @discardableResult
    public static func addAll(in project: inout Project) throws -> Int {
        let picks = suggest(project)
        for (id, transition) in picks { if let index = project.sections.firstIndex(where: { $0.id == id }) { project.sections[index].transition = transition } }
        try project.validate()
        return picks.count
    }
}

/// 57 · Words written for sharing: a description and hashtags (the title is the song's name).
public struct PublishingInfo: Codable, Equatable, Hashable, Sendable {
    public var description: String
    public var hashtags: [String]
    public var language: String
    public init(description: String, hashtags: [String], language: String) {
        self.description = description; self.hashtags = hashtags; self.language = language
    }
    public func validate() throws {
        guard description.count <= 500, hashtags.count <= 12, hashtags.allSatisfy({ !$0.isEmpty && $0.count <= 30 && !$0.contains(" ") }),
              ["en", "ru"].contains(language) else { throw MusicError.invalidProject }
    }
}
