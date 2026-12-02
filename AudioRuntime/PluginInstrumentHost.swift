import Foundation
import MusicDomain

/// 61 · Live AUv3 instruments (BUILD61_ARCHITECT §A3.3; group U owns this file): instantiate out of process, restore
/// `fullState`, the `@convention(c)` trampoline registered with `lg_hosted_attach`, latency and tail observation,
/// detach in two phases (`lg_hosted_detach`, then `lg_hosted_released` before freeing the context).
extension Session {
    /// Called at the end of every `sync()`, beside `syncMasterPlugins()`: attaches the song's plug-in instruments
    /// (`Track.instrumentPlugin`) to hosted slots and detaches removed ones; the stand-in plays until a unit is ready.
    /// Step 0: nothing to do (no song has a plug-in instrument yet).
    func syncInstrumentPlugins() {}
}
