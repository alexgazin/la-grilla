import SwiftUI
import MusicDomain

/// 57 · Applying AI results and other build-57 session actions.
extension Session {
    /// Applies a whole-song candidate as one Undo when the song hasn't changed since it was made.
    /// Returns false (and says why) when it has.
    @discardableResult
    func applyAI(_ candidate: Project, base: Int, toast: String) -> Bool {
        endHarmonyPreview()
        guard project.revision == base else {
            message = NSLocalizedString("The song changed while this was being prepared. Ask again.", comment: "AI apply")
            return false
        }
        let before = project.revision
        edit { $0 = candidate }
        guard project.revision != before else { return false }
        StyleMemoryStore.shared.observe(project)
        showToast(toast)
        return true
    }

    /// Applies actions (re-checked against the song as it is now) as one Undo; mix-only
    /// actions go through the mixer path. Returns the actions that were skipped.
    @discardableResult
    func applyActions(_ actions: [SongAction], toast: String) -> [String] {
        guard !actions.isEmpty else { return [] }
        var skipped: [String] = []
        if actions.allSatisfy(\.isMix) {
            // Nothing changes (e.g. the limiter is already on): no Undo step, no toast.
            var trial = project
            skipped = SongActionResolver.apply(actions, to: &trial)
            guard trial != project else { return skipped }
            mixerImmediate { song in song = trial }
        } else {
            let before = project.revision
            edit { song in skipped = SongActionResolver.apply(actions, to: &song) }
            if project.revision == before { return skipped }
            StyleMemoryStore.shared.observe(project)
        }
        if message == nil { showToast(toast) }
        return skipped
    }
}
