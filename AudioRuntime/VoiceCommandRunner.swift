import Foundation
import MusicDomain

/// 60 · Voice 2.0 (group G, design §21.2.1): runs a whitelisted hands-free command on the session, with one Undo
/// for the ones that change the song, and returns the "Heard …" description. Nothing here is destructive and
/// nothing asks Claude (`HandsFreeGrammar`).
extension Session {
    /// The speech engine of this session (created on first use; `voice` is its slot in `Session`).
    var speech: SpeechEngine {
        if let engine = voice { return engine }
        let engine = SpeechEngine(session: self)
        voice = engine
        return engine
    }

    @discardableResult
    func runHandsFree(_ command: HandsFreeCommand) -> String {
        func say(_ key: String) -> String { NSLocalizedString(key, tableName: "Voice", comment: "Hands-free") }
        switch command {
        case .stop:
            if recording || armed { finishTake() } else if audio.playing { togglePlay() }
            return say("stopped")
        case .play:
            if !audio.playing { togglePlay() }
            return say("playing")
        case .again:
            // To the start of the part or loop, and play.
            if audio.playing { audio.stop() }
            audio.seek(loopRange.lowerBound)
            togglePlay()
            return say("from the top")
        case .record:
            record()
            return say("recording")
        case .tempo(let bpm):
            run(.tempo, .bpm(bpm))
            return String(format: say("tempo %@"), String(bpm))
        case .level(let part, let change):
            edit { project in
                if let role = part.trackRole {
                    for index in project.tracks.indices where project.tracks[index].role == role {
                        project.tracks[index].gain = min(6, max(-60, project.tracks[index].gain + change))
                    }
                } else if var tracks = project.audioTracks {
                    for index in tracks.indices where tracks[index].kind != .instrument {
                        tracks[index].gain = min(6, max(-60, tracks[index].gain + change))
                    }
                    project.audioTracks = tracks
                }
            }
            let amount = change > 0 ? "+\(Int(change))" : "−\(Int(-change))"
            return String(format: say("%1$@ %2$@ dB"), say(part.titleKey), amount)
        case .undo:
            undo()
            return say("undone")
        case .redo:
            redo()
            return say("redone")
        case .stopListening:
            HandsFreeListener.setEnabled(false)
            return say("hands-free off")
        }
    }
}
