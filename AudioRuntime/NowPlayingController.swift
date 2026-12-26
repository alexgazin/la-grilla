import MediaPlayer

/// 66 · K: next / previous move by section while the song plays (lock screen, Control Center, headphones).
/// 84: and to any second, on the slider of the lock screen.
enum StudioRemoteAction:Equatable,Sendable {case play,pause,toggle,stop,nextSection,previousSection,position(Double)}
private enum RemoteCallbacks {
    nonisolated static func handler(_ action:@escaping @MainActor @Sendable()->Void)->(MPRemoteCommandEvent)->MPRemoteCommandHandlerStatus {
        { @Sendable _ in Task{ @MainActor in action() };return .success }
    }
    nonisolated static func position(_ action:@escaping @MainActor @Sendable(Double)->Void)->(MPRemoteCommandEvent)->MPRemoteCommandHandlerStatus {
        { @Sendable event in
            guard let seconds=(event as? MPChangePlaybackPositionCommandEvent)?.positionTime,seconds.isFinite else{return .commandFailed}
            Task{ @MainActor in action(seconds) };return .success
        }
    }
}

/// Installed only after an explicit playback action. No background keep-alive.
@MainActor final class NowPlayingController {
    private var tokens:[Any]=[]
    private var lastUpdate=Date.distantPast
    private var lastPlaying=false
    private var lastSection:String?
    /// 84: the place was just changed on the lock screen; it is shown at once.
    var moved=false
    init(action:@escaping @MainActor @Sendable(StudioRemoteAction)->Void){
        let center=MPRemoteCommandCenter.shared()
        let commands:[(MPRemoteCommand,StudioRemoteAction)]=[(center.playCommand,.play),(center.pauseCommand,.pause),(center.togglePlayPauseCommand,.toggle),(center.stopCommand,.stop),
                                                            (center.nextTrackCommand,.nextSection),(center.previousTrackCommand,.previousSection)]
        for (command,value) in commands {
            command.isEnabled=true;tokens.append(command.addTarget(handler:RemoteCallbacks.handler{action(value)}))
        }
        center.changePlaybackPositionCommand.isEnabled=true
        tokens.append(center.changePlaybackPositionCommand.addTarget(handler:RemoteCallbacks.position{action(.position($0))}))
    }
    /// `section`: the part under the playhead, shown beside the app's name (it changes on a skip at once).
    func update(title:String,seconds:Double,duration:Double,playing:Bool,section:String?=nil){
        guard playing != lastPlaying || section != lastSection || moved || Date().timeIntervalSince(lastUpdate)>=1 else{return}
        moved=false
        lastPlaying=playing;lastSection=section;lastUpdate=Date()
        var info:[String:Any]=[MPMediaItemPropertyTitle:title,MPMediaItemPropertyArtist:"La Grilla",MPMediaItemPropertyPlaybackDuration:duration,MPNowPlayingInfoPropertyElapsedPlaybackTime:seconds,MPNowPlayingInfoPropertyPlaybackRate:playing ? 1.0:0.0]
        if let section,!section.isEmpty{info[MPMediaItemPropertyArtist]=section+" · La Grilla";info[MPMediaItemPropertyAlbumTitle]=section}
        MPNowPlayingInfoCenter.default().nowPlayingInfo=info
    }
    func clear(){MPNowPlayingInfoCenter.default().nowPlayingInfo=nil;lastUpdate = .distantPast;lastPlaying=false;lastSection=nil}
}
