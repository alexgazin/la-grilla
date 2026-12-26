import Foundation
import MusicDomain

/// 57 · Keeps the style profile in a protected file on this iPhone (never in iCloud backups or
/// projects). "Use in AI requests" sends only its one-line summary, with consent.
@MainActor final class StyleMemoryStore {
    static let shared = StyleMemoryStore()
    static let enabledKey = "style.memory.on"
    private(set) var profile = StyleMemoryProfile()
    /// 74: the last songs of this launch only, never saved: variety works inside a session even when the musician turned
    /// learning off (nothing is written to disk and nothing is sent to Claude from here).
    private var ring = StyleMemoryProfile()
    private let url: URL?

    init() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        url = folder?.appendingPathComponent("StyleMemory.json")
        if let url, let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(StyleMemoryProfile.self, from: data) { profile = saved }
    }

    /// Learning is on unless the musician turned it off.
    var learning: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) == nil || UserDefaults.standard.bool(forKey: Self.enabledKey) }

    func observe(_ project: Project) {
        guard learning, !ProcessInfo.processInfo.arguments.contains("--uitesting") || ProcessInfo.processInfo.arguments.contains("--style-memory") else { return }
        profile.observe(project); save()
    }
    /// 74 · Remembers a generated song's fingerprint so the next one sounds different (`Variety`), without learning the
    /// musician's taste from it (the weights stay as they are). With learning off it stays in this launch's ring.
    func recordGenerated(_ project: Project) {
        guard !ProcessInfo.processInfo.arguments.contains("--uitesting") || ProcessInfo.processInfo.arguments.contains("--style-memory") else { return }
        let fingerprint = GenerationFingerprint(project: project)
        if learning { profile.remember(fingerprint); save() } else { ring.remember(fingerprint) }
    }
    func observe(words: String) { guard learning else { return }; profile.observe(words: words); save() }
    func remove(_ category: StyleMemoryProfile.Category, _ key: String) { profile.remove(category, key); save() }
    func clear() { profile = StyleMemoryProfile(); save() }

    /// The line added to AI requests, when allowed.
    var summaryForRequests: String? {
        AIConsent.granted().contains(.styleMemory) ? profile.summary : nil
    }

    /// 65: the last songs for a request like `words`, for the rules on this iPhone (nothing when
    /// learning is off).
    func recent(for words: String) -> [GenerationFingerprint] { learning ? profile.recent(similarTo: words) : ring.recent(similarTo: words) }

    /// 65: the same for a Claude request, only when the musician allowed sending the style memory.
    func recentForRequests(_ words: String) -> [GenerationFingerprint] {
        AIConsent.granted().contains(.styleMemory) && learning ? profile.recent(similarTo: words) : []
    }

    private func save() {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(profile).write(to: url, options: [.atomic, .completeFileProtection])
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            var target = url; try? target.setResourceValues(values)
        } catch {}
    }
}
