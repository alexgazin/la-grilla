import Foundation

// MARK: - 61 · The stem library (BUILD61_ARCHITECT §A1.2; group T owns this file)
//
// Stems live outside projects, in `Application Support/Stems/<source sha256>/`:
// - `source.<ext>`: the import, kept so the song can be separated again;
// - `<model>/<rangeStart>-<rangeEnd>/{vocals,drums,bass,other|backing}.caf` and `stemset.json`;
// - `job.checkpoint` while a separation runs.
// Everything is excluded from backup. A `.stem` audio record is resolved here, not in the project folder, so
// `ProjectStore` never copies it; portable files leave stems out unless the musician includes them.
//
// Step 0 holds the layout (pure paths). Group T adds the store: records, remove stems / remove completely, the
// space used, the resolution of `.stem` assets and re-linking by (source, model, kind).
public enum StemLibrary {
    /// `Application Support/Stems`.
    public static let folder = "Stems"
    public static let recordFile = "stemset.json"
    public static let checkpointFile = "job.checkpoint"

    /// `<source sha256>/`, relative to the library.
    public static func sourceFolder(_ sourceSha256: String) -> String { sourceSha256 + "/" }
    /// `<source sha256>/source.<ext>`.
    public static func sourcePath(_ sourceSha256: String, extension ext: String) -> String { sourceFolder(sourceSha256) + "source." + ext.lowercased() }
    /// `<source sha256>/<model>/<range>/`: the set's folder (its id with a trailing slash).
    public static func setFolder(_ record: StemSetRecord) -> String { record.id + "/" }
    /// `<set folder>/vocals.caf`.
    public static func stemPath(_ record: StemSetRecord, kind: StemKind) -> String { setFolder(record) + kind.rawValue + ".caf" }
    /// The file a stem reference names, relative to the library (`<set>/<kind>.caf`).
    public static func path(of ref: StemRef) -> String { ref.set + "/" + ref.kind.rawValue + ".caf" }
}
