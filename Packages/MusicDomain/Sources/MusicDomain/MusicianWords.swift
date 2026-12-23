import Foundation

/// 84 · What a musician writes to the app in their own words: a description of a song, wishes, a change to the mix or to a few bars.
///
/// One length everywhere. Until 84 every request had its own (200, 300, 400, 1500 or 2000 characters), some of them only on the way
/// to Claude, so the end of a long description was cut without a word. The fields show the count and stop at the same length.
public enum MusicianWords {
    public static let limit = 2000

    /// `text` as a request carries it: without the empty space around it, at most `limit` characters.
    public static func sent(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }
}
