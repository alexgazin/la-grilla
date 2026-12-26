import Foundation
public struct CompiledNote: Equatable, Sendable {
    public var tick: Int; public var duration: Int; public var pitch: Int; public var velocity: Int; public var track: Int; public var pad: Int = -1;public var instrument:Int=0
    /// I9: a sung syllable, written to MIDI as a lyric event.
    public var lyric: String? = nil
    /// 59: the note's bends and vibrato (`NoteEvent.expression`), carried through `PlaybackFeel` to
    /// the kernel's note curves and to MIDI bends. Nil for every note before 59.
    public var expression: NoteExpression? = nil
    /// 85: how far the song's touch (`DrumTouch`) moved the note, in ticks. The feel looks for the grid at `tick - nudge`.
    public var nudge = 0
    /// 85: a quiet stroke of the drummer's hands (`DrumTouch.ghosts`): its loudness is final, no accent is laid on it.
    public var isGhost = false
    /// 85: the velocity a file for other programs carries, where it is not `velocity`: that one is chosen for this app's recordings.
    public var fileVelocity: Int? = nil
}
public enum Compiler {
    public static let drumMap = [36,38,42,46,39,37,45,47,50,49,51,54,56,75,70,82]
    public static let padNames = ["Kick","Snare","Closed hat","Open hat","Clap","Rim","Low tom","Mid tom","High tom","Crash","Ride","Tambourine","Cowbell","Clave","Shaker","Perc"]
    public static func bassPitch(for chord:Chord,register:Int)->Int {
        if let exact=chord.rootBassPitch{return exact}
        let root=chord.bassPitchClass
        return (root==0 ? 36:24+root)+register*12
    }
    /// 65 · The lowest note the derived bass plays: its catalog instrument's (E1 for most basses, A2
    /// for the solo cello, whose recordings start there), E1 for the stand-in synth
    /// (`AudibleArrangement`); nil for a classic bass, which plays exactly as before.
    public static func bassFloor(_ track:Track)->Int? {
        if let entry=InstrumentCatalog.entry(track.studioSound),!entry.isKit{return entry.range.lowerBound}
        return AudibleArrangement.isStandIn(track.synth) ? 28:nil
    }
    /// 65 · The derived root moved up by octaves to `floor` (a root the chord sets exactly stays).
    public static func bassPitch(for chord:Chord,register:Int,floor:Int?)->Int {
        var pitch=bassPitch(for:chord,register:register)
        if let floor,chord.rootBassPitch==nil{while pitch<floor && pitch+12<=127{pitch+=12}}
        return pitch
    }
    /// 85: the notes as they are written, without the song's drum touch: for what goes back into patterns and for comparing versions.
    static func written(_ project: Project, range: Range<Int>? = nil) -> [CompiledNote] {
        guard project.drumTouch != nil else { return notes(project, range: range) }
        var plain = project
        plain.drumTouch = nil
        return notes(plain, range: range)
    }
    public static func notes(_ project: Project, range: Range<Int>? = nil) -> [CompiledNote] {
        let range = range ?? 0..<project.length
        var result: [CompiledNote] = []
        // 56: sections with a texture, bass style or calm/dense version render through BackingRender.
        // 58: so does a song or part with a feel or a strum hand (strum, voicings, bass articulation).
        let feelOn = project.feel != nil || project.sections.contains { $0.backing?.feel != nil || $0.backing?.strumHand != nil }
        // 65: parts with a voicing (`SectionBacking.voicing`, a generated song's texture) do too.
        let styles = Set(project.sections.compactMap { $0.backing?.voicing })
        let shaped = project.sections.contains { !($0.backing?.isClassic ?? true) } || feelOn || !styles.isEmpty
        let bassIndex = project.tracks.firstIndex(where: {$0.role == .bass})
        // 65 · R: a bass line on a melody track (the track builder's) also keeps the voicings' bottom clear.
        // 84: a bass that rests in every part ("no bass") leaves the chords their low root.
        let hasBass = StyleBand.hasBass(project)
        let bassFeel = feelOn ? bassIndex.map { BackingFeel(song: project.feel, bpm: project.bpm, dice: FeelDice(track: project.tracks[$0].id), bass808: BackingFeel.is808(project.tracks[$0])) } : nil
        for (index, track) in project.tracks.enumerated() where track.role != .bass {
            // 84: locked chords keep the voicing they were locked with (`Track.overBass`).
            let overBass = track.overBass ?? hasBass
            let chordFeel = feelOn && track.role == .harmony ? BackingFeel(song: project.feel, bpm: project.bpm, dice: FeelDice(track: track.id), hasBass: track.overBass ?? (bassIndex != nil && hasBass)) : nil
            for clip in track.clips where clip.muted != true {
                guard let pattern = project.patterns.first(where: {$0.id == clip.patternID}), pattern.length > 0 else { continue }
                let ordered = track.role == .harmony && shaped ? pattern.chords.sorted { $0.tick < $1.tick } : pattern.chords
                // 58 · Р3: one voicing per chord of the pattern, the same on every pass of the loop.
                let voiced = chordFeel == nil ? [] : VoiceLeading.voicings(ordered.map(\.chord))
                // 65 · R: each chord in every voicing the parts ask for, voice-led across the pattern in
                // the register of the chord track's instrument (one voicing per chord on every pass).
                var styled: [ChordVoicing: [[Int]?]] = [:]
                let entry = styles.isEmpty && !project.sections.contains { BackingVariety.variant($0.backing?.variety) != nil } ? nil : InstrumentCatalog.entry(track.studioSound)
                let reach = entry?.range ?? 0...127
                if track.role == .harmony, !styles.isEmpty {
                    for style in styles { styled[style] = VoiceLeading.voicings(ordered.map(\.chord), style: style, for: entry, hasBass: overBass, scale: project.pitchClasses) }
                }
                for cycle in stride(from: -clip.offset, to: clip.length, by: pattern.length) {
                    if track.role == .harmony {
                        for (position, chord) in ordered.enumerated() {
                            let local = cycle + chord.tick; let start = max(0, local); let end = min(clip.length, local + chord.duration)
                            guard end > start else { continue }
                            if shaped {
                                var feel = chordFeel
                                if voiced.indices.contains(position) { feel?.voicing = voiced[position] }
                                let chordStyles = styled.compactMapValues { $0.indices.contains(position) ? $0[position] : nil }
                                result += BackingRender.chordNotes(chord.chord, start: clip.start + start, end: clip.start + end, velocity: chord.velocity ?? 88, sections: project.sections, track: index, instrument: project.instrumentPitches, feel: feel,
                                                                   styled: chordStyles, hasBass: overBass, reach: reach, strummed: entry == nil || PartArticulation.kind(of: track) == .strum)
                                if let bass = bassIndex {
                                    var next = ordered.count > 1 ? ordered[(position + 1) % ordered.count].chord : nil
                                    // 84: at the end of a part the bass leads into the part that follows, not back into this one.
                                    if end == clip.length, BackingVariety.variant(BackingRender.section(at: clip.start + start, in: project.sections)?.backing?.variety) != nil,
                                       let after = track.clips.first(where: { $0.muted != true && $0.start == clip.start + end }), let pattern = project.patterns.first(where: { $0.id == after.patternID }),
                                       let first = pattern.chords.first(where: { $0.tick == after.offset }) { next = first.chord }
                                    result += BackingRender.bassNotes(chord.chord, next: next, start: clip.start + start, end: clip.start + end, project: project, track: bass, feel: bassFeel)
                                }
                                continue
                            }
                            for pitch in chord.chord.notes { result.append(CompiledNote(tick: clip.start + start, duration: end - start, pitch: pitch, velocity: chord.velocity ?? 88, track: index)) }
                            if let bass = bassIndex {
                                result.append(CompiledNote(tick: clip.start + start, duration: max(1, Int(Double(end-start) * project.bassGate)), pitch: bassPitch(for:chord.chord,register:project.bassOctave,floor:bassFloor(project.tracks[bass])), velocity: 94, track: bass,instrument:2))
                            }
                        }
                    } else if track.role == .melody {
                        for note in pattern.notes ?? [] {
                            let local=cycle+note.tick;let start=max(0,local);let end=min(clip.length,local+note.duration)
                            if end>start{var compiled=CompiledNote(tick:clip.start+start,duration:end-start,pitch:note.pitch,velocity:note.velocity,track:index,instrument:3);if local>=0{compiled.lyric=note.syllable};compiled.expression=note.expression;compiled.cropExpression(by:start-local);result.append(compiled)}
                        }
                    } else {
                        let mutedTakes = Set((pattern.drumTakes ?? []).filter { $0.muted == true }.map(\.id))
                        let pass = (cycle + clip.offset) / max(1, pattern.length)
                        for drum in pattern.drums where !(drum.take.map(mutedTakes.contains) ?? false) && cycle + drum.tick >= 0 && cycle + drum.tick < clip.length && (0..<16).contains(drum.pad) && !track.isPadMuted(drum.pad) {
                            // I25: a chance step plays on some passes — the same ones every time (live = export).
                            if let chance = drum.probability, StepChance.roll(drum.id, pass: pass, clip: clip.id) >= chance { continue }
                            // I27: a ratchet repeats inside its sixteenth.
                            for hit in drum.ratchet.map({ Ratchet.expand(drum, times: $0) }) ?? [drum] where cycle + hit.tick < clip.length {
                                result.append(CompiledNote(tick: clip.start + cycle + hit.tick, duration: 120, pitch: drumMap[drum.pad], velocity: hit.velocity, track: index, pad: drum.pad,instrument:1))
                            }
                        }
                    }
                }
            }
        }
        // 60: session players (group R) play the parts that have them, before the drums are shaped;
        // a song without players compiles exactly as before.
        if project.sections.contains(where: { $0.backing?.players != nil }) { result = SessionPlayers.apply(result, project: project) }
        if shaped { result = BackingRender.shapeDrums(result, project: project) }
        // 65: tracks that rest in a part (a build's layers enter one by one), before the transitions,
        // so a bass pickup can lead into the part where the bass comes in.
        if project.sections.contains(where: { !($0.backing?.restingTracks ?? []).isEmpty }) { result = StyleForms.applyRests(result, project: project) }
        // 57: fills, stops and crashes at the ends of parts.
        if project.sections.contains(where: { $0.transition != nil }) { result = TransitionRender.apply(result, project: project) }
        // 85: the drums' touch last, over everything the drums and the band play: ghosts, swing, the snare's place.
        if project.drumTouch != nil { result = DrumTouchPlayer.apply(result, project: project) }
        // I22: a section in another key moves its pitched notes (drums keep their pads).
        let shifted = project.sections.contains { ($0.transpose ?? 0) != 0 }
        if shifted {
            for index in result.indices where result[index].pad < 0 {
                if let section = project.sections.first(where: { $0.start <= result[index].tick && result[index].tick < $0.start + $0.length }),
                   let amount = section.transpose, amount != 0 {
                    result[index].pitch = min(127, max(0, result[index].pitch + amount))
                }
            }
        }
        return result.compactMap { note in
            // 85: a stroke moved ahead of its beat belongs to that beat: it is not lost at the range's start, nor heard at the end before it.
            if note.nudge < 0, note.tick - note.nudge >= range.upperBound { return nil }
            let start = max(note.tick, range.lowerBound); let end = min(note.tick + note.duration, range.upperBound)
            guard end > start else { return nil }; var n = note; n.tick = start - range.lowerBound; n.duration = end-start; if n.nudge != 0 { n.nudge += start - note.tick }; n.cropExpression(by: start - note.tick); return n
        }.sorted { $0.tick == $1.tick ? $0.pitch < $1.pitch : $0.tick < $1.tick }
    }
}
public struct MIDIControl:Sendable {
    public var tick:Int;public var track:Int;public var number:Int;public var value:Int
    public init(tick:Int,track:Int,number:Int,value:Int){self.tick=tick;self.track=track;self.number=number;self.value=value}
}
public struct MIDIMarker:Sendable {
    public var tick:Int;public var text:String
    public init(tick:Int,text:String){self.tick=tick;self.text=text}
}
/// 59 · A channel message a build-59 feature adds to a track of a MIDI export: a program change
/// (`MIDIProgramExport`, group C) or pitch bend and RPN messages (`MIDIBendExport`, group F).
public struct MIDIExtraEvent: Equatable, Sendable {
    /// Ticks from the start of the exported range.
    public var tick: Int
    /// Project track index.
    public var track: Int
    /// Order at equal ticks among the track's events: note-offs 0, controls and lyrics 1, note-ons 2.
    public var priority: Int
    /// Status nibble (0x80…0xE0); the exporter adds the channel.
    public var status: UInt8
    /// The data bytes (0…127), one or two.
    public var data: [UInt8]
    /// An MPE member channel; nil = the track's channel.
    public var channel: Int?
    public init(tick: Int, track: Int, priority: Int = 1, status: UInt8, data: [UInt8], channel: Int? = nil) {
        self.tick = tick; self.track = track; self.priority = priority; self.status = status; self.data = data; self.channel = channel
    }
    var isValid: Bool {
        status & 0x0F == 0 && (0x80...0xE0).contains(status) && (1...2).contains(data.count) && data.allSatisfy { $0 <= 127 } && (channel.map { (0...15).contains($0) } ?? true)
    }
}

/// 59 · The hook `MIDIExporter.data` calls: every extra event of the song's build-59 features. A
/// classic song gets none, so its MIDI file stays byte-identical.
public enum MIDIExtras {
    public static func events(_ project: Project, notes: [CompiledNote], range: Range<Int>) -> [MIDIExtraEvent] {
        MIDIProgramExport.events(project, notes: notes, range: range) + MIDIBendExport.events(project, notes: notes, range: range)
    }
    /// MPE member channels by note index (into `notes`); empty = every note on its track's channel.
    public static func noteChannels(_ project: Project, notes: [CompiledNote]) -> [Int: Int] {
        MIDIBendExport.noteChannels(project, notes: notes)
    }
    /// 60 · Tracks a build-60 feature adds after the song's own (the sung line with its lyric events,
    /// group H's `MIDISungLine`). None for a song without sung-note data, so its MIDI file stays byte-identical.
    public static func extraTracks(_ project: Project, range: Range<Int>) -> [MIDIExtraTrack] { MIDISungLine.tracks(project, range: range) }
}

/// 60 · A whole track a build-60 feature adds to a MIDI export, after the song's tracks: its name, its
/// channel and notes (ticks from the start of the exported range; a note's `lyric` becomes a lyric
/// event, `track` is ignored).
public struct MIDIExtraTrack: Equatable, Sendable {
    public var name: String
    public var channel: Int
    public var notes: [CompiledNote]
    public init(name: String, channel: Int, notes: [CompiledNote]) { self.name = name; self.channel = channel; self.notes = notes }
}
public enum MIDIExporter {
    private struct Event { var tick: Int; var priority: Int; var bytes: [UInt8] }
    public static func data(_ project: Project, range: Range<Int>? = nil) throws -> Data {
        try project.validate(); let range = range ?? 0..<project.length
        guard range.lowerBound >= 0, range.upperBound <= project.length, !range.isEmpty else { throw MusicError.invalidProject }
        let sectionMarkers=project.sections.filter{$0.start<range.upperBound && $0.start+$0.length>range.lowerBound}.map{MIDIMarker(tick:max(0,$0.start-range.lowerBound),text:$0.name)}
        // I39: the musician's own markers travel with the MIDI file.
        let noteMarkers=(project.markers ?? []).filter{range.contains($0.tick)}.map{MIDIMarker(tick:$0.tick-range.lowerBound,text:String($0.text.prefix(200)))}
        let markers=(sectionMarkers+noteMarkers).sorted{$0.tick<$1.tick}
        let notes=Compiler.notes(project,range:range)
        // 59: program changes and bends of the song's instruments and sung notes (none for a classic song).
        // 60: tracks of build-60 features after the song's own (none for a classic song).
        return try sequence(project,notes:notes,duration:range.count,markers:markers,extras:MIDIExtras.events(project,notes:notes,range:range),noteChannels:MIDIExtras.noteChannels(project,notes:notes),extraTracks:MIDIExtras.extraTracks(project,range:range))
    }
    public static func sequence(_ project:Project,notes:[CompiledNote],duration:Int,markers:[MIDIMarker]=[],controls:[MIDIControl]=[],extras:[MIDIExtraEvent]=[],noteChannels:[Int:Int]=[:],extraTracks:[MIDIExtraTrack]=[])throws->Data {
        try project.validate()
        guard (1...songTickLimit).contains(duration),notes.count<=200_000,markers.count<=16384,controls.count<=150_000,extras.count<=200_000,extraTracks.count<=8 else{throw MusicError.limit}
        guard extraTracks.allSatisfy({track in (0...15).contains(track.channel) && track.name.utf8.count<=512 && track.notes.count<=200_000 && track.notes.allSatisfy{$0.tick>=0 && $0.tick<duration && $0.duration>0 && $0.duration<=duration-$0.tick && (0...127).contains($0.pitch) && (1...127).contains($0.velocity)}})else{throw MusicError.invalidProject}
        guard extras.allSatisfy({$0.isValid && (0...duration).contains($0.tick) && project.tracks.indices.contains($0.track)}),noteChannels.allSatisfy({notes.indices.contains($0.key) && (0...15).contains($0.value)})else{throw MusicError.invalidProject}
        guard notes.allSatisfy({$0.tick>=0 && $0.tick<duration && $0.duration>0 && $0.duration<=duration-$0.tick && (0...127).contains($0.pitch) && (1...127).contains($0.velocity) && project.tracks.indices.contains($0.track)}),markers.allSatisfy({(0...duration).contains($0.tick) && $0.text.utf8.count<=512}),controls.allSatisfy({(0...duration).contains($0.tick) && project.tracks.indices.contains($0.track) && (0...127).contains($0.number) && (0...127).contains($0.value)})else{throw MusicError.invalidProject}
        let tempo = Int((60_000_000 / project.bpm).rounded())
        func meta(_ type: UInt8, _ bytes: [UInt8]) -> [UInt8] { [0xff,type] + vlq(bytes.count) + bytes }
        // Circle-of-fifths signature counts for the spelling the app writes (MusicalNotation): major C, Db, D, Eb, E, F, F#, G, Ab, A, Bb, B; minor C, C#, D, Eb, E, F, F#, G, G#, A, Bb, B.
        let majorFifths = [0,-5,2,-3,4,-1,6,1,-4,3,-2,5]
        let minorFifths = [-3,4,-1,-6,1,-4,3,-2,5,0,-5,2]
        let fifths = project.minor ? minorFifths[project.keyRoot] : majorFifths[project.keyRoot]
        var conductor = [Event(tick: 0, priority: 0, bytes: meta(3, Array(project.name.utf8))), Event(tick: 0, priority: 1, bytes: meta(0x51, [UInt8((tempo>>16)&255),UInt8((tempo>>8)&255),UInt8(tempo&255)])), Event(tick: 0, priority: 2, bytes: meta(0x58,[4,2,24,8])), Event(tick: 0, priority: 3, bytes: meta(0x59,[UInt8(bitPattern: Int8(fifths)),project.minor ? 1 : 0]))]
        for marker in markers {conductor.append(Event(tick:marker.tick,priority:4,bytes:meta(6,Array(marker.text.utf8))))}
        var result = Data(Array("MThd".utf8) + be(6,4) + be(1,2) + be(project.tracks.count+1+extraTracks.count,2) + be(ppq,2))
        func chunk(_ events: [Event]) -> Data {
            var bytes: [UInt8] = []; var previous = 0
            for e in events.sorted(by: { $0.tick == $1.tick ? $0.priority < $1.priority : $0.tick < $1.tick }) { bytes += vlq(e.tick - previous) + e.bytes; previous = e.tick }
            bytes += vlq(duration - previous) + [0xff,0x2f,0]
            return Data(Array("MTrk".utf8) + be(bytes.count,4) + bytes)
        }
        result.append(chunk(conductor))
        var melodyChannel=2
        for (i,t) in project.tracks.enumerated() {
            let channel = t.role == .drums ? 9 : t.role == .bass ? 1 : t.role == .melody ? melodyChannel:0
            if t.role == .melody {melodyChannel+=1}
            var events = [Event(tick: 0, priority: -1, bytes: meta(3,Array(t.displayName.utf8)))]
            for control in controls where control.track==i {events.append(Event(tick:control.tick,priority:1,bytes:[UInt8(0xb0|channel),UInt8(control.number),UInt8(control.value)]))}
            for extra in extras where extra.track==i {events.append(Event(tick:extra.tick,priority:extra.priority,bytes:[extra.status|UInt8(extra.channel ?? channel)]+extra.data))}
            for (index,n) in notes.enumerated() where n.track == i {
                let noteChannel = noteChannels[index] ?? channel
                if let lyric = n.lyric, !lyric.isEmpty { events.append(Event(tick: n.tick, priority: 1, bytes: meta(5, Array(lyric.utf8.prefix(64))))) }
                events.append(Event(tick: n.tick, priority: 2, bytes: [UInt8(0x90|noteChannel),UInt8(n.pitch),UInt8(min(127,max(1,n.fileVelocity ?? n.velocity)))]))
                events.append(Event(tick: n.tick+n.duration, priority: 0, bytes: [UInt8(0x80|noteChannel),UInt8(n.pitch),0]))
            }
            result.append(chunk(events))
        }
        for track in extraTracks {
            var events = [Event(tick: 0, priority: -1, bytes: meta(3,Array(track.name.utf8)))]
            for n in track.notes {
                if let lyric = n.lyric, !lyric.isEmpty { events.append(Event(tick: n.tick, priority: 1, bytes: meta(5, Array(lyric.utf8.prefix(64))))) }
                events.append(Event(tick: n.tick, priority: 2, bytes: [UInt8(0x90|track.channel),UInt8(n.pitch),UInt8(n.velocity)]))
                events.append(Event(tick: n.tick+n.duration, priority: 0, bytes: [UInt8(0x80|track.channel),UInt8(n.pitch),0]))
            }
            result.append(chunk(events))
        }
        return result
    }
    private static func be(_ n: Int, _ size: Int) -> [UInt8] { (0..<size).reversed().map {UInt8((n >> ($0*8)) & 255)} }
    private static func vlq(_ n: Int) -> [UInt8] { var value = n; var bytes = [UInt8(value & 127)]; value >>= 7; while value > 0 { bytes.insert(UInt8(value & 127)|128,at:0); value >>= 7 }; return bytes }
}
