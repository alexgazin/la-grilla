import Foundation

public struct VoicePlacement:Sendable {public let project:Project;public let trackID:UUID
    public init(project:Project,trackID:UUID){self.project=project;self.trackID=trackID}
}
extension Arrangement {
    public static func voiceCandidate(_ project:Project,sectionID:UUID,target:UUID?,notes:[NoteEvent],source:AudioAssetRecord)throws->VoicePlacement {
        try project.validate();try source.validate()
        guard !notes.isEmpty,let section=project.sections.first(where:{$0.id==sectionID})else{throw MusicError.invalidProject}
        var result=project
        let id:UUID
        if let target{guard result.tracks.contains(where:{$0.id==target && $0.role == .melody})else{throw MusicError.invalidProject};id=target}
        else{try result.addMelody();id=result.tracks.last!.id}
        guard let index=result.tracks.firstIndex(where:{$0.id==id})else{throw MusicError.invalidProject}
        if !(result.audioAssets ?? []).contains(where:{$0.id==source.id}){guard (result.audioAssets ?? []).count<8 else{throw MusicError.assetLimit};if result.audioAssets==nil{result.audioAssets=[]};result.audioAssets?.append(source)}
        else{guard result.audioAssets?.first(where:{$0.id==source.id})==source else{throw MusicError.invalidProject}}
        let end=section.start+section.length;var clips:[Clip]=[]
        for c in result.tracks[index].clips {
            let clipEnd=c.start+c.length
            if clipEnd<=section.start || c.start>=end{clips.append(c);continue}
            if c.start<section.start{var left=c;left.id=UUID();left.length=section.start-c.start;clips.append(left)}
            if clipEnd>end,let pattern=result.patterns.first(where:{$0.id==c.patternID}){var right=c;right.id=UUID();right.start=end;right.length=clipEnd-end;right.offset=(c.offset+end-c.start)%pattern.length;clips.append(right)}
        }
        let pattern=Pattern(length:section.length,notes:notes);result.patterns.append(pattern)
        var clip=Clip(patternID:pattern.id,start:section.start,length:section.length);clip.sourceAssetID=source.id;clips.append(clip)
        result.tracks[index].clips=clips.sorted{$0.start<$1.start}
        result.removeUnusedPatterns()
        try result.validate();return VoicePlacement(project:result,trackID:id)
    }

    /// 59 · Bars a part needs to hold notes that run `end` ticks past its start (whole bars, at
    /// least its current length, at most 64 bars and the song's 128).
    public static func voiceBars(_ project:Project,sectionID:UUID,end:Int)->Int? {
        guard let section=project.sections.first(where:{$0.id==sectionID})else{return nil}
        let current=section.length/barTicks
        let wanted=max(current,(end+barTicks-1)/barTicks)
        let room=maximumSongBars-(project.length-section.length)/barTicks
        return min(wanted,64,room)
    }

    /// 59 · `voiceCandidate` for a take that may be longer than its part (a free take): the part
    /// grows by the bars the notes need, in the same edit, so one Undo restores the song; notes
    /// that would still run past 64 bars or the song's 128 are left out.
    public static func voiceCandidate(_ project:Project,sectionID:UUID,target:UUID?,notes:[NoteEvent],source:AudioAssetRecord,extending:Bool)throws->VoicePlacement {
        guard extending,let section=project.sections.first(where:{$0.id==sectionID})else{
            return try voiceCandidate(project,sectionID:sectionID,target:target,notes:notes,source:source)
        }
        let end=notes.map{$0.tick+$0.duration}.max() ?? 0
        var grown=project
        if end>section.length,let bars=voiceBars(project,sectionID:sectionID,end:end),bars*barTicks>section.length {
            grown=try resized(project,sectionID:sectionID,bars:bars)
        }
        guard let length=grown.sections.first(where:{$0.id==sectionID})?.length else{throw MusicError.invalidProject}
        let kept=notes.filter{$0.tick<length}.map{note in var cut=note;cut.duration=min(note.duration,length-note.tick);return cut}
        return try voiceCandidate(grown,sectionID:sectionID,target:target,notes:kept,source:source)
    }

    /// 59 · The drum track's pattern for exactly `section`, splitting its clips around the part
    /// (existing hits and takes are kept), so a take can be added to this part alone.
    static func ownPattern(_ project:inout Project,track index:Int,section:Section)->Int {
        let track=project.tracks[index],end=section.start+section.length
        var pattern=materialize(project,track:track,section:section)
        pattern.length=section.length
        var clips:[Clip]=[]
        for c in track.clips {
            let clipEnd=c.start+c.length
            if clipEnd<=section.start || c.start>=end{clips.append(c);continue}
            if c.start<section.start{var left=c;left.id=UUID();left.length=section.start-c.start;clips.append(left)}
            if clipEnd>end,let source=project.patterns.first(where:{$0.id==c.patternID}){var right=c;right.id=UUID();right.start=end;right.length=clipEnd-end;right.offset=(c.offset+end-c.start)%source.length;clips.append(right)}
        }
        project.patterns.append(pattern)
        clips.append(Clip(patternID:pattern.id,start:section.start,length:section.length))
        project.tracks[index].clips=clips.sorted{$0.start<$1.start}
        return project.patterns.count-1
    }

    /// 59 · Beatbox: the hits become a new "Beatbox" take on the drum track over the part; earlier
    /// takes stay in the takes list. `hits` are (tick from the part's start where it was played,
    /// pad, velocity); `timing` places them (as sung, 1/16 or 1/8). Returns the song and the take.
    public static func beatboxCandidate(_ project:Project,sectionID:UUID,hits:[(tick:Int,pad:Int,velocity:Int)],timing:TakeTiming)throws->(project:Project,take:UUID) {
        try project.validate();try timing.validate()
        guard !hits.isEmpty,let section=project.sections.first(where:{$0.id==sectionID}),let drums=project.tracks.firstIndex(where:{$0.role == .drums})else{throw MusicError.invalidProject}
        var result=project
        let patternIndex=ownPattern(&result,track:drums,section:section)
        let number=(result.patterns[patternIndex].drumTakes ?? []).map(\.number).max().map{$0+1} ?? 1
        var take=DrumTake(number:number,label:"Beatbox");take.timing=timing
        result.patterns[patternIndex].drumTakes=(result.patterns[patternIndex].drumTakes ?? [])+[take]
        let length=section.length
        for hit in hits where (0..<length).contains(hit.tick) && (0..<16).contains(hit.pad) {
            var event=DrumEvent(tick:hit.tick,pad:hit.pad,velocity:min(127,max(1,hit.velocity)))
            event.take=take.id;event.played=hit.tick
            result.patterns[patternIndex].drums.append(event)
        }
        _ = try DrumTakeTiming.apply(timing,take:take.id,in:&result.patterns[patternIndex])
        result.removeUnusedPatterns()
        try result.validate()
        return (result,take.id)
    }

    /// 59 · Chords: the part's chords on the chord track are replaced by `chords` (ticks from the
    /// part's start); other parts stay as they are.
    public static func chordsCandidate(_ project:Project,sectionID:UUID,chords:[ChordEvent])throws->Project {
        try project.validate()
        guard !chords.isEmpty,let section=project.sections.first(where:{$0.id==sectionID}),let harmony=project.tracks.firstIndex(where:{$0.role == .harmony})else{throw MusicError.invalidProject}
        var result=project
        let patternIndex=ownPattern(&result,track:harmony,section:section)
        var placed:[ChordEvent]=[]
        for chord in chords.sorted(by:{$0.tick<$1.tick}) {
            let start=max(placed.last.map{$0.tick+$0.duration} ?? 0,chord.tick),end=min(section.length,chord.tick+chord.duration)
            guard end>start else{continue}
            placed.append(ChordEvent(tick:start,duration:end-start,chord:chord.chord,velocity:chord.velocity))
        }
        guard !placed.isEmpty else{throw MusicError.invalidProject}
        result.patterns[patternIndex].chords=placed
        result.removeUnusedPatterns()
        try result.validate()
        return result
    }
}
