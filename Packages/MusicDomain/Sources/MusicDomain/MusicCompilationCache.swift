import Foundation

/// A single most-recent compilation, owned by the serialized control path.
/// This is a value cache, not a revision/UUID or hash-based promise: every input
/// read by Compiler.notes participates in the exact signature. Pattern and clip
/// arrays retain their copy-on-write storage; hits create no replacement arrays.
/// Audio layout, tempo, loop and generation publication remain the caller's job.
public struct MusicCompilationCache:Sendable {
    private struct TrackInput:Equatable,Sendable {
        let role:TrackRole
        let clips:[Clip]
        /// Muted pads drop out of the compiled drums.
        let mutedPads:[Int]?
    }
    private struct SectionInput:Equatable,Sendable {
        let start:Int,length:Int,transpose:Int?,backing:SectionBacking?,transition:SectionTransition?
        init(_ section:Section){start=section.start;length=section.length;transpose=section.transpose;backing=section.backing;transition=section.transition}
        func matches(_ section:Section)->Bool {
            start==section.start && length==section.length && transpose==section.transpose && backing==section.backing && transition==section.transition
        }
    }
    private struct Inputs:Equatable,Sendable {
        let patterns:[Pattern]
        let tracks:[TrackInput]
        let length:Int
        let range:Range<Int>
        let bassOctave:Int
        let bassGate:Double
        /// Section bounds, transpose and 56 backing choices change compiled notes too
        /// (names, colours and lyrics do not).
        let sections:[SectionInput]
        /// 57: a handpan scale's notes (from the scale and key) shape the handpan ripple texture.
        /// They cover `scale` and `keyRoot`: a new layout or key changes these pitches.
        let instrument:[Int]?
        /// 58: the song's feel (parts' own feels are in `sections`), and the tempo while any feel is
        /// set, since strum spreads are milliseconds turned into ticks.
        let feel:FeelLevel?
        let feelTempo:Double?
        /// 65: the derived bass's lowest note follows the bass track's instrument (`Compiler.bassFloor`).
        let bassFloor:Int?
        /// 85: the drums' touch and what it reads beside the notes (`DrumTouch.Reading`); nil without one.
        let touch:DrumTouch.Reading?

        static func bassFloor(_ project:Project)->Int? {
            project.tracks.first{$0.role == .bass}.flatMap(Compiler.bassFloor)
        }

        static func feelTempo(_ project:Project)->Double? {
            // A strum hand alone also times the strum in milliseconds.
            let anyFeel=project.feel != nil || project.sections.contains { $0.backing?.feel != nil || $0.backing?.strumHand != nil }
            return anyFeel ? project.bpm:nil
        }

        init(_ project:Project,range:Range<Int>){
            patterns=project.patterns
            tracks=project.tracks.map{TrackInput(role:$0.role,clips:$0.clips,mutedPads:$0.mutedPads)}
            length=project.length;self.range=range
            bassOctave=project.bassOctave;bassGate=project.bassGate;sections=project.sections.map(SectionInput.init)
            instrument=project.instrumentPitches
            feel=project.feel;feelTempo=Self.feelTempo(project)
            bassFloor=Self.bassFloor(project)
            touch=DrumTouch.Reading(project)
        }
        func matches(_ project:Project,range:Range<Int>)->Bool {
            guard self.range==range,length==project.length,
                  bassOctave==project.bassOctave,bassGate==project.bassGate,sections.count==project.sections.count,
                  patterns==project.patterns,tracks.count==project.tracks.count,
                  instrument==project.instrumentPitches else{return false}
            guard feel==project.feel,feelTempo==Self.feelTempo(project),bassFloor==Self.bassFloor(project),touch==DrumTouch.Reading(project) else{return false}
            // Do not build a temporary [TrackInput] on every fader move. Exact
            // array equality keeps COW's fast path while detecting in-place
            // musical edits even when project UUID/revision did not change.
            for index in sections.indices where !sections[index].matches(project.sections[index]) { return false }
            for index in tracks.indices {
                guard tracks[index].role==project.tracks[index].role,
                      tracks[index].clips==project.tracks[index].clips,
                      tracks[index].mutedPads==project.tracks[index].mutedPads else{return false}
            }
            return true
        }
    }
    private struct Entry:Sendable {
        let inputs:Inputs
        let notes:[CompiledNote]
    }
    private var entry:Entry?
    /// Lifetime count of actual Compiler.notes calls; reset() releases the
    /// retained compilation without concealing earlier compilation work.
    public private(set) var compileCount=0
    public var retainedCompilationCount:Int{entry == nil ? 0:1}
    public var cachedNoteCount:Int{entry?.notes.count ?? 0}
    public init(){}

    public mutating func notes(_ project:Project,range:Range<Int>?=nil)->[CompiledNote] {
        let range=range ?? 0..<project.length
        if let entry,entry.inputs.matches(project,range:range){return entry.notes}
        let notes=Compiler.notes(project,range:range)
        entry=Entry(inputs:Inputs(project,range:range),notes:notes)
        if compileCount<Int.max{compileCount+=1}
        return notes
    }
    /// Drop the one retained signature/result when the owning renderer resets.
    /// A graph reprepare can reuse this pure music value; it does not authorize
    /// skipping the caller's new-kernel snapshot submission.
    public mutating func reset(){entry=nil;performed=nil}

    /// 58 · The notes as the live engine plays them: `PlaybackFeel` over the cached compilation
    /// (the whole song), with nothing moved before `loopStart`. A song on the grid gets the
    /// compiled notes themselves. The result is kept with the compilation it came from; track
    /// identities seed the feel, so they are part of its signature.
    /// 65: then each realism track's articulation (`PartArticulation`), also on the grid; the
    /// articulation of every track and the tempo are part of the signature.
    public mutating func performedNotes(_ project:Project,loopStart:Int=0,loopEnd:Int = .max)->[CompiledNote] {
        // 85: a stroke moved ahead of the loop's first beat plays on it; the one ahead of the beat after the loop is not heard in it.
        let compiled=DrumTouchPlayer.hold(notes(project),from:loopStart,until:loopEnd)
        let kinds=PartArticulation.kinds(project),articulated=kinds.contains{$0 != nil}
        guard project.playsWithFeel || articulated else{performed=nil;return compiled}
        let identities=project.tracks.map(\.id),tempo=articulated ? project.bpm:0
        if let performed,performed.compilation==compileCount,performed.loopStart==loopStart,performed.loopEnd==loopEnd,performed.tracks==identities,
           performed.kinds==kinds,performed.tempo==tempo{return performed.notes}
        let felt=PhraseDynamics.apply(PlaybackFeel.apply(compiled,project:project,floor:loopStart,end:project.length),project:project)
        let result=articulated ? PartArticulation.apply(felt,project:project):felt
        performed=Performed(compilation:compileCount,loopStart:loopStart,loopEnd:loopEnd,tracks:identities,kinds:kinds,tempo:tempo,notes:result)
        return result
    }
    private struct Performed:Sendable {
        let compilation:Int
        let loopStart:Int
        let loopEnd:Int
        let tracks:[UUID]
        let kinds:[PartArticulation.Kind?]
        let tempo:Double
        let notes:[CompiledNote]
    }
    private var performed:Performed?
}
