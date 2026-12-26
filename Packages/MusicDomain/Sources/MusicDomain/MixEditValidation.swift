import Foundation

/// The caller must hold a full-validation certificate for `baseline`.
/// Only History calls this path. Shared COW music buffers are compared by value;
/// IDs/revisions alone never establish that two projects contain the same music.
enum MixEditValidation {
    static func validateChange(from baseline:Project,to candidate:Project)throws {
        guard candidate.master.isFinite,(-61...6).contains(candidate.master),
              candidate.tracks.count==baseline.tracks.count else{throw MusicError.invalidProject}
        try candidate.masterEQ?.validate()
        try candidate.masterFX?.validate()
        var normalized=candidate
        normalized.master=baseline.master
        normalized.masterEQ=baseline.masterEQ
        normalized.masterFX=baseline.masterFX
        // 58: the studio mix is a mix edit (its limiter is masterFX.limiter above).
        normalized.studioMix=baseline.studioMix
        // 84: so is mastering 2.0 ("louder", "warmer" while it is on).
        try candidate.mastering?.validate()
        normalized.mastering=baseline.mastering
        normalized.revision=baseline.revision
        normalized.modified=baseline.modified
        for index in candidate.tracks.indices {
            let track=candidate.tracks[index]
            try track.equalizer?.validate()
            normalized.tracks[index].equalizer=baseline.tracks[index].equalizer
            guard track.gain.isFinite,(-61...6).contains(track.gain),
                  track.pan.isFinite,(-1...1).contains(track.pan) else{throw MusicError.invalidProject}
            normalized.tracks[index].gain=baseline.tracks[index].gain
            normalized.tracks[index].pan=baseline.tracks[index].pan
            normalized.tracks[index].mute=baseline.tracks[index].mute
            normalized.tracks[index].solo=baseline.tracks[index].solo
            // 84: a MIDI controller's knobs (I52) move the synth, the reverb send and the drive. The kit's choke groups are music.
            try track.synth?.validate();try track.dynamics?.validate()
            guard track.synth==nil || track.role != .drums,
                  (track.dynamics?.chokeGroups ?? [])==(baseline.tracks[index].dynamics?.chokeGroups ?? []) else{throw MusicError.invalidProject}
            normalized.tracks[index].synth=baseline.tracks[index].synth
            normalized.tracks[index].dynamics=baseline.tracks[index].dynamics
        }
        // 84 · A recorded track and a stem have a level, a pan, mute, solo, sends and processing as well. Until build 84 every one of
        // those controls ended here as "The project contains invalid musical data" and changed nothing.
        let recorded=baseline.audioTracks ?? [],mixed=candidate.audioTracks ?? []
        guard mixed.count==recorded.count else{throw MusicError.invalidProject}
        for index in mixed.indices {
            let track=mixed[index]
            guard track.gain.isFinite,(-61...6).contains(track.gain),
                  track.pan.isFinite,(-1...1).contains(track.pan) else{throw MusicError.invalidProject}
            try track.sends?.validate();try track.inserts?.validate();try track.vocoder?.validate()
            normalized.audioTracks?[index].gain=recorded[index].gain
            normalized.audioTracks?[index].pan=recorded[index].pan
            normalized.audioTracks?[index].mute=recorded[index].mute
            normalized.audioTracks?[index].solo=recorded[index].solo
            normalized.audioTracks?[index].sends=recorded[index].sends
            normalized.audioTracks?[index].inserts=recorded[index].inserts
            normalized.audioTracks?[index].vocoder=recorded[index].vocoder
        }
        // The first send or chain makes the song a newer schema, whose limits differ: that one edit is checked in full.
        if candidate.schemaVersion != baseline.schemaVersion {
            try candidate.validate()
            normalized.schemaVersion=baseline.schemaVersion
        }else{
            guard candidate.schemaVersion==candidate.requiredSchemaVersion else{throw MusicError.invalidProject}
        }
        guard normalized==baseline else{throw MusicError.invalidProject}
    }
}
