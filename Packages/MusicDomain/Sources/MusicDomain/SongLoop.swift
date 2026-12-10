import Foundation

/// 65 · The song's loop as the transport plays it. Andrey's build-64 note: on a 44-bar arrangement only
/// the selected Intro (bars 1–4) looped, and letting the song go on took a search. The loop was on for
/// every song and four bars long (Whole song starts from a 4-bar sketch, and opening a song kept the
/// last song's length), and it starts at the selected part, so a selection silently held playback.
/// Now, as in a DAW, a song with parts plays through unless the musician asks for a loop; a one-part
/// sketch still loops like a jam; and while a loop holds playback inside part of the song the
/// transport says so (`span`) with a tap that lets the song play on.
public enum SongLoop {
    /// A song with parts plays through; a one-part sketch loops, as a jam does.
    public static func loopsByDefault(sectionCount: Int) -> Bool { sectionCount <= 1 }

    /// After an edit that changed the song's length or parts: a loop that covered the whole song keeps
    /// covering it (the new bar count); a one-part sketch that grew into a song with parts plays through
    /// (`loop` false), and a song brought back to one part loops again (`loop` true: Undo of Whole song
    /// gives the sketch back as it was). Nil keeps the loop as it is: an explicit part loop, or nothing
    /// changed; `loop` nil keeps it on or off.
    public static func afterEdit(loopBars: Int, oldBars: Int, newBars: Int,
                                 oldSections: Int, newSections: Int) -> (bars: Int, loop: Bool?)? {
        guard oldBars != newBars || oldSections != newSections, newBars > 0, loopBars >= oldBars else { return nil }
        let grewIntoSong = newBars > oldBars && oldSections <= 1 && newSections > 1
        let backToSketch = oldSections > 1 && newSections <= 1
        return (newBars, grewIntoSong ? false : backToSketch ? true : nil)
    }

    /// What the transport shows while a loop holds playback: the part (or parts) and the bars.
    public struct Span: Equatable, Sendable {
        /// The part the loop starts in, or "Verse – Chorus" when it runs over several; "" outside every part.
        public let title: String
        /// Song bars, from 1, both ends included.
        public let firstBar: Int
        public let lastBar: Int
        /// "1–4", like the part chips; one bar: "5".
        public var bars: String { firstBar == lastBar ? "\(firstBar)" : "\(firstBar)–\(lastBar)" }
    }

    /// The loop's span while it holds playback inside part of the song; nil when the loop plays the
    /// whole song (nothing is held) or the range is empty.
    public static func span(range: Range<Int>, songLength: Int, sections: [Section]) -> Span? {
        guard songLength > 0, !range.isEmpty, range.lowerBound > 0 || range.upperBound < songLength else { return nil }
        let first = sections.first { $0.start <= range.lowerBound && range.lowerBound < $0.start + $0.length }
        let last = sections.first { $0.start < range.upperBound && range.upperBound <= $0.start + $0.length }
        let title: String
        switch (first, last) {
        case let (first?, last?) where first.id != last.id: title = first.name + " – " + last.name
        case let (first?, _): title = first.name
        case let (nil, last?): title = last.name
        default: title = ""
        }
        return Span(title: title, firstBar: range.lowerBound / barTicks + 1,
                    lastBar: max(range.lowerBound / barTicks + 1, (range.upperBound + barTicks - 1) / barTicks))
    }
}
