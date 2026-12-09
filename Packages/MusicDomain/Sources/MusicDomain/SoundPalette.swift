import Foundation

/// Versioned built-in synthesis. Versions 1 and 2 preserve their historical
/// rendering exactly; Warm and Bright are actual alternate renderer palettes.
public enum SoundPalette:Int,CaseIterable,Sendable {
    case legacy=1,classic=2,warm=3,bright=4
    public static let selectable:[SoundPalette]=[.classic,.warm,.bright]
}

/// The Sound sheet's palette choice (after IPA 61). While an instrument plays the track no palette is
/// chosen, so "Apply sound" stays off until a palette is picked: it used to start on the old palette
/// and put it back over the instrument the browser had just set.
public extension Track {
    /// The palette the sheet starts on: none while a recorded or catalog instrument plays the track.
    var paletteSelection: Int? { instrumentSample == nil && studioSound == nil ? presetVersion : nil }
    /// Applying `version` changes the track: another palette, or a palette in place of an instrument.
    func appliesPalette(_ version: Int?) -> Bool {
        guard let version, SoundPalette(rawValue: version) != nil else { return false }
        return version != presetVersion || instrumentSample != nil || studioSound != nil
    }
}

/// 63 · The Sound sheet's one main button. An instrument chosen in the browser and not applied yet
/// is offered there ("Apply “Marimba”"), never dropped for the old palette; while one is being put on
/// the track the button waits and the sheet stays.
public enum SoundSheetAction: Equatable, Sendable {
    /// The browser's instrument is being put on the track.
    case applying
    /// An instrument was chosen in the browser and the track does not play it yet.
    case applyInstrument
    /// A palette other than what plays (another palette, or a palette in place of an instrument).
    case applyPalette
    /// An instrument plays and nothing else is chosen: the button closes the sheet.
    case done
    /// The chosen palette already plays: nothing to apply.
    case unchanged

    /// `palette`: the palette row picked in the sheet (nil: none). `pendingInstrument`: the browser
    /// holds a chosen instrument the track does not play. `applying`: that instrument is on its way.
    public static func decide(track: Track, palette: Int?, pendingInstrument: Bool, applying: Bool) -> SoundSheetAction {
        if applying { return .applying }
        if pendingInstrument { return .applyInstrument }
        if track.appliesPalette(palette) { return .applyPalette }
        if palette == nil, track.instrumentSample != nil || track.studioSound != nil { return .done }
        return .unchanged
    }

    /// False while applying and when nothing would change.
    public var enabled: Bool { self != .applying && self != .unchanged }
}

public enum TrackSoundPreview {
    /// A disposable one-bar example, never a mutation of the source document.
    /// Track identities and roles remain stable for the real audio routing.
    public static func project(from source:Project,trackID:UUID,palette:SoundPalette)throws->Project {
        try source.validate()
        guard let selected=source.tracks.firstIndex(where:{$0.id==trackID}) else{throw MusicError.invalidProject}
        var preview=source
        preview.sections=[Section(name:source.sections[0].name,length:barTicks)]
        preview.sections[0].id=source.sections[0].id
        preview.patterns=[];preview.performanceTakes=nil;preview.audioAssets=nil
        preview.masterFX=nil
        // Audition never raises either mixer level above the user's setting.
        preview.master=min(-6,source.master)
        for index in preview.tracks.indices {
            preview.tracks[index].clips=[]
            preview.tracks[index].mute=index != selected
            preview.tracks[index].solo=false
        }
        preview.tracks[selected].gain=min(-6,source.tracks[selected].gain)
        preview.tracks[selected].presetVersion=palette.rawValue
        preview.tracks[selected].instrumentSample = nil
        preview.tracks[selected].studioSound = nil   // 58: a built-in palette, never a studio recording
        var pattern=Pattern(length:barTicks)
        let role=preview.tracks[selected].role
        switch role {
        case .drums:
            for tick in [0,1920]{pattern.drums.append(DrumEvent(tick:tick,pad:0,velocity:96))}
            for tick in [960,2880]{pattern.drums.append(DrumEvent(tick:tick,pad:1,velocity:92))}
            for tick in stride(from:0,to:barTicks,by:480){pattern.drums.append(DrumEvent(tick:tick,pad:2,velocity:65))}
        case .harmony,.bass:
            pattern.chords=[ChordEvent(tick:0,duration:barTicks,chord:Chord(root:source.keyRoot,quality:source.minor ? .minor:.major))]
        case .melody:
            for (index,interval) in [0,source.minor ? 3:4,7].enumerated(){
                pattern.notes?.append(NoteEvent(tick:index*960,duration:720,pitch:60+source.keyRoot+interval,velocity:90))
            }
        }
        preview.patterns=[pattern]
        // Bass is compiled from harmony; mute the harmony bus, not its source.
        let sourceTrack=role == .bass ? 0:selected
        preview.tracks[sourceTrack].clips=[Clip(patternID:pattern.id,start:0,length:barTicks)]
        try preview.validate()
        return preview
    }
}
