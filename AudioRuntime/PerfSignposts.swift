import Foundation
import os

/// 61 · The intervals of the profiling plan for old iPhones (docs/release/PERFORMANCE_PLAN.md, architect §A6.3):
/// subsystem `com.alexgazin.LaGrilla`, category `perf`, read by `scripts/device/profile.sh` from an Instruments
/// trace (os_signpost). Names are fixed, so traces from different builds compare. Signposts cost nothing while no
/// tool is recording; never call these from the audio thread.
enum PerfSignposts {
    static let subsystem = "com.alexgazin.LaGrilla"
    static let category = "perf"
    static let signposter = OSSignposter(subsystem: subsystem, category: category)

    /// The plan's interval names (the integrator places the ones outside mastering: song open, bank decode, stems
    /// segment, hosted render, room apply, export block).
    static let songOpen: StaticString = "Song open"
    static let bankDecode: StaticString = "Bank decode"
    static let stemsSegment: StaticString = "Stems segment"
    static let hostedRender: StaticString = "Hosted render"
    static let roomApply: StaticString = "Room apply"
    static let exportBlock: StaticString = "Export block"
    static let masterMeasure: StaticString = "Master measure"
    static let masterPlan: StaticString = "Master plan"

    static func begin(_ name: StaticString) -> OSSignpostIntervalState { signposter.beginInterval(name, id: signposter.makeSignpostID()) }
    static func end(_ name: StaticString, _ state: OSSignpostIntervalState) { signposter.endInterval(name, state) }

    /// Runs `body` inside an interval.
    static func interval<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let state = begin(name)
        defer { end(name, state) }
        return try body()
    }
}
