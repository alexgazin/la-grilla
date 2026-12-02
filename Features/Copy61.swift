import SwiftUI

// 61 · The five string tables of build 61 (step 0; complete, so no group needs to edit this file). Each feature reads
// its own table, as the 60 tables do (`VocalCopy`, `LatencyCopy`): `text` for a String, `format` for a phrase with
// values (never `LocalizedStringKey` interpolation), `key` for components that take a `LocalizedStringKey` with the
// text already localized. Localizable.strings stays frozen.

/// `Stems.strings` (group T; P's karaoke and practice keys too).
enum StemsCopy {
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Stems", comment: "") }
    static func format(_ key: String, _ arguments: CVarArg...) -> String { String(format: text(key), locale: Locale.current, arguments: arguments) }
    static func key(_ key: String) -> LocalizedStringKey { LocalizedStringKey(text(key)) }
}

/// `Room.strings` (group J).
enum RoomCopy {
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Room", comment: "") }
    static func format(_ key: String, _ arguments: CVarArg...) -> String { String(format: text(key), locale: Locale.current, arguments: arguments) }
    static func key(_ key: String) -> LocalizedStringKey { LocalizedStringKey(text(key)) }
}

/// `Plugins.strings` (group U).
enum PluginCopy {
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Plugins", comment: "") }
    static func format(_ key: String, _ arguments: CVarArg...) -> String { String(format: text(key), locale: Locale.current, arguments: arguments) }
    static func key(_ key: String) -> LocalizedStringKey { LocalizedStringKey(text(key)) }
}

/// `Tablet.strings` (group I).
enum TabletCopy {
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Tablet", comment: "") }
    static func format(_ key: String, _ arguments: CVarArg...) -> String { String(format: text(key), locale: Locale.current, arguments: arguments) }
    static func key(_ key: String) -> LocalizedStringKey { LocalizedStringKey(text(key)) }
}

/// `Master.strings` (group M).
enum MasterCopy {
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Master", comment: "") }
    static func format(_ key: String, _ arguments: CVarArg...) -> String { String(format: text(key), locale: Locale.current, arguments: arguments) }
    static func key(_ key: String) -> LocalizedStringKey { LocalizedStringKey(text(key)) }
}
