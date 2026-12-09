import Foundation

/// A source take covers one uninterrupted region of the backing arrangement.
/// Ending at the section/loop edge keeps every captured note inside its target.
/// 59: takes run up to `VoiceTake.maximumSeconds` (120 s). A free take ("Free, no beat") is not
/// bound to the part: it records with the transport stopped, up to the limit, and a take longer
/// than its part lengthens the song when it is added (`Arrangement.voiceCandidate(…extending:)`).
public struct VoiceCapturePlan:Equatable,Sendable {
    public let sectionID:UUID
    public let startTick:Int
    public let offsetTicks:Int
    public let captureTicks:Int
    public let delay:Double
    public let duration:Double
    /// 59: recorded without the beat; may run past the part's end.
    public let freeTake:Bool
    init(sectionID:UUID,startTick:Int,offsetTicks:Int,captureTicks:Int,delay:Double,duration:Double,freeTake:Bool=false){
        self.sectionID=sectionID;self.startTick=startTick;self.offsetTicks=offsetTicks;self.captureTicks=captureTicks;self.delay=delay;self.duration=duration;self.freeTake=freeTake
    }
    public static func make(project:Project,selectedSectionID:UUID,tick:Double,playing:Bool,loop:Bool,range:Range<Int>,minimumLead:Double,maximumDuration:Double=VoiceTake.maximumSeconds)throws->VoiceCapturePlan {
        try project.validate()
        guard tick.isFinite,minimumLead.isFinite,minimumLead>=0,minimumLead<=600,maximumDuration.isFinite,maximumDuration>0,maximumDuration<=VoiceTake.maximumSeconds,range.lowerBound>=0,range.upperBound<=project.length,!range.isEmpty,
              let selected=project.sections.first(where:{$0.id==selectedSectionID})else{throw MusicError.invalidProject}
        let speed=project.bpm/60*Double(ppq)
        let start:Int,delay:Double
        if !playing {start=selected.start;delay=minimumLead}
        else if loop {
            let length=Double(range.count),raw=(tick-Double(range.lowerBound)).truncatingRemainder(dividingBy:length),position=raw<0 ? raw+length:raw
            let first=length-position
            let cycles=max(0,ceil((minimumLead*speed-first)/length))
            start=range.lowerBound;delay=(first+cycles*length)/speed
        }else {
            let future=tick+minimumLead*speed
            guard future<Double(range.upperBound)else{throw VoiceCapturePlanError.arrangementEnded}
            start=Int(ceil(future/Double(barTicks)))*barTicks
            guard range.contains(start)else{throw VoiceCapturePlanError.arrangementEnded}
            delay=(Double(start)-tick)/speed
        }
        guard let section=project.sections.first(where:{$0.start<=start && start<$0.start+$0.length})else{throw MusicError.invalidProject}
        let edge=playing && loop ? min(section.start+section.length,range.upperBound):section.start+section.length
        let length=min(edge-start,Int((maximumDuration*speed).rounded(.down)))
        guard length>0,delay>=minimumLead-0.000_001,delay<=600 else{throw MusicError.invalidProject}
        return VoiceCapturePlan(sectionID:section.id,startTick:start,offsetTicks:start-section.start,captureTicks:length,delay:max(minimumLead,delay),duration:Double(length)/speed)
    }
    /// 59 · "Free, no beat": a take for `sectionID` that starts after `minimumLead` with the
    /// transport stopped and may last up to `maximumDuration`, past the part's end.
    public static func free(project:Project,sectionID:UUID,minimumLead:Double,maximumDuration:Double=VoiceTake.maximumSeconds)throws->VoiceCapturePlan {
        try project.validate()
        guard minimumLead.isFinite,minimumLead>=0,minimumLead<=600,maximumDuration.isFinite,maximumDuration>0,maximumDuration<=VoiceTake.maximumSeconds,
              let section=project.sections.first(where:{$0.id==sectionID})else{throw MusicError.invalidProject}
        let speed=project.bpm/60*Double(ppq)
        let length=max(1,Int((maximumDuration*speed).rounded(.down)))
        return VoiceCapturePlan(sectionID:section.id,startTick:section.start,offsetTicks:0,captureTicks:length,delay:minimumLead,duration:Double(length)/speed,freeTake:true)
    }
    /// Seconds a take over the selected part may last: to the part's end, at most the take limit.
    public static func partSeconds(project:Project,sectionID:UUID)->Double {
        guard let section=project.sections.first(where:{$0.id==sectionID}),project.bpm>0 else{return VoiceTake.maximumSeconds}
        return min(VoiceTake.maximumSeconds,Double(section.length)/Double(ppq)*60/project.bpm)
    }
    public func place(_ source:[NoteEvent],sectionLength:Int)throws->[NoteEvent] {
        guard sectionLength>0,offsetTicks>=0,offsetTicks<=sectionLength,captureTicks>0,captureTicks<=sectionLength-offsetTicks else{throw MusicError.invalidProject}
        return try source.map{note in
            guard note.tick>=0,note.tick<captureTicks,note.duration>0,note.duration<=captureTicks-note.tick else{throw MusicError.invalidProject}
            var placed=note;placed.tick+=offsetTicks;return placed
        }
    }
    /// 59 · Notes of a take in ticks from the part's start: `place` for a take inside its part; a
    /// free take keeps every note, however far past the part's end it runs.
    public func placeAny(_ source:[NoteEvent],sectionLength:Int)throws->[NoteEvent] {
        guard freeTake else{return try place(source,sectionLength:sectionLength)}
        return try source.map{note in
            guard note.tick>=0,note.duration>0,note.tick+note.duration<=songTickLimit else{throw MusicError.invalidProject}
            var placed=note;placed.tick+=offsetTicks;return placed
        }
    }
}
public enum VoiceCapturePlanError:Error,LocalizedError {
    case arrangementEnded
    public var errorDescription:String?{NSLocalizedString("There is no next bar before the arrangement ends. Loop a section or rewind, then record again.",comment:"")}
}
