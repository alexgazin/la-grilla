import Foundation

/// 74 · Anti-repeat choice. A song is built from small lists (the style's chord sounds, the guitar player, the drummer, the
/// intro…); picking the same slot of the same list every time made songs sound alike. `Variety.pick` chooses among options
/// with a pure, seeded weighting that avoids what the last songs used in that slot. Nothing here reads the clock or a random
/// source: the same (options, slot, seed, recent) gives the same answer, so "Another version" and replays stay reproducible.
public enum Variety {
    /// What a choice is for (it also salts the seed, so two slots never move in lockstep).
    public enum Slot: String, Sendable, CaseIterable {
        case chords, bass, lead, kit, intro, texture, bassStyle, guitarPlayer, drummer, band, riff, key
    }

    static func mix(_ value: UInt64) -> UInt64 {
        var z = value &+ 0x9E3779B97F4A7C15
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    static func salt(_ slot: Slot) -> UInt64 {
        slot.rawValue.utf8.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 }
    }

    /// A number in 0..<1, a pure function of the seed and the slot.
    public static func unit(seed: UInt64, slot: Slot, salt extra: UInt64 = 0) -> Double {
        Double(mix(seed ^ salt(slot) ^ mix(extra)) >> 11) / Double(1 << 53)
    }

    /// The weight of an option that the last songs used `recent` times in this slot: the newest three count most.
    static func weight(of option: String, recent: [String]) -> Double {
        // `recent` is newest last.
        let newest = recent.suffix(3), older = recent.dropLast(min(3, recent.count)).suffix(9)
        let near = newest.filter { $0 == option }.count, far = older.filter { $0 == option }.count
        return max(0.02, pow(0.25, Double(near)) * pow(0.6, Double(far)))
    }

    /// Picks an option. Without recent songs it is the legacy index (`seed % count`), so a caller's fixed seed keeps its old
    /// result; with them, options the last songs used are much less likely, and a value used by the last song is never chosen
    /// while another exists (`strict`).
    public static func pick<T>(_ options: [T], slot: Slot, seed: UInt64, recent: [String], strict: Bool = false, name: (T) -> String) -> T? {
        guard !options.isEmpty else { return nil }
        if options.count == 1 { return options[0] }
        if recent.isEmpty { return options[Int(seed % UInt64(options.count))] }
        var candidates = Array(options.enumerated())
        if strict, let last = recent.last {
            let others = candidates.filter { name($0.element) != last }
            if !others.isEmpty { candidates = others }
        }
        let weights = candidates.map { weight(of: name($0.element), recent: recent) }
        let total = weights.reduce(0, +)
        var target = unit(seed: seed, slot: slot) * total
        for (candidate, weight) in zip(candidates, weights) {
            target -= weight
            if target < 0 { return candidate.element }
        }
        return candidates.last?.element
    }

    /// Strings overload for ids.
    public static func pick(_ options: [String], slot: Slot, seed: UInt64, recent: [String], strict: Bool = false) -> String? {
        pick(options, slot: slot, seed: seed, recent: recent, strict: strict) { $0 }
    }

    /// The values the last songs used in a slot, newest last (songs without the field are skipped).
    public static func recentValues(_ slot: Slot, in recent: [GenerationFingerprint]) -> [String] {
        recent.compactMap { $0.value(for: slot) }
    }
}
