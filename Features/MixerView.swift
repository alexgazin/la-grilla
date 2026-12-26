import SwiftUI
import MusicDomain

struct MixerView: View {
    @Bindable var session: Session
    @State private var synthTrack: SynthTarget?
    /// U48: a double tap on a channel name renames the track.
    @State private var renamingTrack: UUID?
    @State private var renameText = ""
    /// Gain when the current fader drag began; the drag moves relative to it.
    @State private var dragStartGain: Double?
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var activeFader: Int?
    @State private var equalizer: EQDestination?
    /// U60: simple mode keeps inserts and automation behind "Show more".
    @AppStorage(InterfacePreferences.featureLevelKey) private var featureLevel = FeatureLevel.full.rawValue
    @State private var showMore = false
    private var advanced: Bool { showMore || (FeatureLevel(rawValue: featureLevel) ?? .full) == .full }
    /// 61 · I: the iPad shell's class (`.phone` everywhere else: 120 pt strips that scroll, as before).
    @Environment(\.tablet) private var tablet
    /// 61 · I: the travel scale of the current fader drag (×0.1 with ⌥ on iPad, else 1).
    @State private var dragScale = 1.0
    /// 66 · The channel whose details are open (a long press on its row, or "Details…" in its menu; `masterBus` for the master).
    @State private var details: Int?

    var body: some View {
        Group {
            if dynamicType.isAccessibilitySize { accessibleMixer }
            // 66 · On a phone the channels are rows, every one in reach (guidelines report, «Микшер и браузер звуков»).
            else if !tablet.layout.isTablet { phoneMixer }
            else { standardMixer }
        }
        // 61 · I: the EQ and the synth are panels: sheets on the iPhone, the inspector from a 1,000 pt iPad window.
        .luzPanel(item:$equalizer) { destination in EqualizerView(session:session,destination:destination) }
        .renameAlert("Rename track", item: $renamingTrack, text: $renameText, limit: 40) { id, name in
            session.edit { p in if let i = p.tracks.firstIndex(where: { $0.id == id }) { p.tracks[i].name = name } }
        }
        .luzPanel(item:$synthTrack) { target in SynthEditorView(session: session, trackID: target.id) }
        .onChange(of: tablet.requests) { old, new in tabletRequest(old, new) }
        .onChange(of: equalizer != nil) { _, open in if open, tablet.inspectorIsColumn { synthTrack = nil } }
        .onChange(of: synthTrack != nil) { _, open in if open, tablet.inspectorIsColumn { equalizer = nil } }
        .onAppear { StudioSignposts.endMixer() }
        .onDisappear { finishGesture() }
        .onChange(of: session.performance.replaying) { _, replaying in
            if replaying { finishGesture() }
        }
    }

    private var standardMixer: some View {
        GeometryReader { geometry in
            // Keep useful fader travel even when the landscape workspace scrolls.
            // Small iPhones: strips follow the visible height so Mute, Solo and Pan stay on screen.
            let tight = geometry.size.height < 560
            let stripHeight = tight ? max(300, geometry.size.height - 92) : min(500, max(464, geometry.size.height - 88))
            // 61 · I: on the iPad shell every channel fits (120, 104 or 88 pt); the iPhone keeps 120 and 108.
            let strips = TabletLayout.mixerStrips(layout: tablet.layout, canvasWidth: Double(geometry.size.width), tracks: session.displayProject.tracks.count)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    deskHeading
                    console(height: stripHeight, tight: tight, strip: CGFloat(strips.strip), master: CGFloat(strips.master))
                    MasterSpectrum(audio: session.audio)
                    deskFootnote
                }
                .padding(.horizontal, tablet.layout.isTablet ? CGFloat(TabletLayout.mixerTabletMargin) : 16)
                .padding(.top, 16)
                .padding(.bottom, 18)
                .disabled(session.performance.replaying)
            }
            // 58: the strips stay sharp where they meet the floating console (an instrument, never blurred);
            // 66: and where they pass under the floating header at the top.
            .scrollEdgeEffectStyle(.hard, for: .vertical)
        }
    }

    /// 84: one line where there is room for it (the iPad), two smaller lines beside the buttons on a phone, nothing on
    /// the narrowest. It was one line everywhere, and every iPhone showed "Find your ba…".
    private var heading: some View {
        ViewThatFits(in: .horizontal) {
            Text("Find your balance.").font(.system(size: 25, weight: .semibold)).tracking(-0.7).lineLimit(1)
            Text("Find your balance.").font(.system(size: 17, weight: .semibold)).tracking(-0.3).lineLimit(2).minimumScaleFactor(0.65)
                .fixedSize(horizontal: false, vertical: true).frame(minWidth: 62, idealWidth: 62, maxWidth: 130, alignment: .leading)
            Color.clear.frame(width: 0, height: 0)
        }
    }

    private var deskHeading: some View {
        HStack(alignment: .center, spacing: 12) {
            heading.frame(maxWidth: .infinity, alignment: .leading)
            Button { session.endHarmonyPreview(); session.sheet = .palettes } label: {
                Label("Palettes", systemImage: "paintpalette").font(.caption.weight(.semibold))
                    .frame(minHeight: 44).padding(.horizontal, 10)
                    .background(Color.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: StudioMetrics.controlRadius, style: .continuous))
            }.buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("mixer.palettes")
                .disabled(session.performance.contextActive)
            // 57: "vocals louder, drums further back" → a previewed mix change, one Undo.
            Button { session.endHarmonyPreview(); session.presentEditor(.mixWords) } label: {
                Label("Mix in words", systemImage: "text.bubble").labelStyle(.iconOnly).font(.system(size: 17, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(Color.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: StudioMetrics.controlRadius, style: .continuous))
            }.buttonStyle(StudioQuietButtonStyle()).accessibilityIdentifier("mixer.say")
                .disabled(session.performance.contextActive)
            // I37: write level and pan moves into automation while playing.
            if advanced {
            Button { session.automationRecording.toggle(); Luz.Haptics.selection() } label: {
                Label("Automation", systemImage: session.automationRecording ? "record.circle.fill" : "record.circle")
                    .labelStyle(.iconOnly).font(.system(size: 18, weight: .medium))
                    .foregroundStyle(session.automationRecording ? Color.record : Color.muted)
                    .frame(width: 44, height: 44)
                    .background(Color.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: StudioMetrics.controlRadius, style: .continuous))
            }
            .buttonStyle(StudioQuietButtonStyle())
            .accessibilityLabel(Text(LocalizedStringKey(session.automationRecording ? "Stop writing automation" : "Write automation")))
            .accessibilityAddTraits(session.automationRecording ? .isSelected : [])
            .accessibilityIdentifier("mixer.automation")
            .disabled(session.performance.contextActive)
            } else {
                Button { withAnimation(Luz.Motion.morph) { showMore = true } } label: {
                    Label("Show more", systemImage: "ellipsis.circle").labelStyle(.iconOnly).font(.system(size: 18, weight: .medium))
                        .frame(width: 44, height: 44)
                        .background(Color.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: StudioMetrics.controlRadius, style: .continuous))
                }
                .buttonStyle(StudioQuietButtonStyle())
                .accessibilityLabel("Show more")
                .accessibilityIdentifier("mixer.show-more")
            }
            MixPresetMenu(session: session)
            if tablet.layout.isTablet { unsoloAllButton }
            // 57: the decorative "STEREO" mark gave its place to "Mix in words", so the
            // heading still fits a small iPhone and the strips below keep their position.
            // 58: the studio mix lives on the master strip (its "STEREO OUT" box and its menu),
            // not here: one more 44 pt button would push the heading past a 375 pt screen.
        }
    }

    /// `strip` and `master`: the strip widths (120 and 108 on the iPhone; 61 · I: narrower on an iPad that shows
    /// every channel, where strips under 120 pt stack M over S to keep 44 pt keys).
    private func console(height: CGFloat, tight: Bool = false, strip: CGFloat = 120, master: CGFloat = 108) -> some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(session.displayProject.tracks.enumerated()), id: \.element.id) { index, track in
                        channel(index: index, track: track, height: height, tight: tight, narrow: strip < 120)
                            .frame(width: strip)
                            .overlay(alignment: .trailing) { consoleSeam }
                    }
                    // 60: audio tracks after the MIDI tracks, before the master, behind a thin divider.
                    if !(session.displayProject.audioTracks ?? []).isEmpty {
                        Rectangle().fill(Color.outline).frame(width: 2).padding(.vertical, 8).accessibilityHidden(true)
                        ForEach(Array((session.displayProject.audioTracks ?? []).enumerated()), id: \.element.id) { lane, track in
                            MixerAudioStrip(session: session, track: track, lane: lane, height: height, tight: tight)
                                .frame(width: strip)
                                .overlay(alignment: .trailing) { consoleSeam }
                        }
                    }
                }
            }
            .scrollIndicators(.visible)
            channel(index: masterBus, track: nil, height: height, tight: tight, narrow: master < 108)
                .frame(width: master)
                .background(Color.raised.opacity(0.45))
                .overlay(alignment: .leading) { consoleSeam }
        }
        .frame(height: height)
        .background(Color.panel)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.outline.opacity(contrast == .increased ? 1 : 0.8), lineWidth: 1)
        }
        .overlay(alignment: .top) {
            Capsule().fill(Color.studioText.opacity(0.12))
                .frame(height: 1).padding(.horizontal, 20)
        }
    }

    // MARK: 66 · The phone's mixer: one row a channel

    /// 66 · The mixer on a phone: the master first, then every track and audio track as a row, so each level, pan,
    /// mute and solo reads at once without sideways scrolling (the strips showed two channels at a time). A long press
    /// on a row's free space opens its details; "Unsolo all" stays in one place above the rows.
    private var phoneMixer: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                deskHeading
                HStack(spacing: 8) {
                    Text(TransportText.string("Channels")).font(.footnote.weight(.semibold)).foregroundStyle(Color.muted)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    unsoloAllButton
                }
                VStack(spacing: 0) {
                    phoneRow(index: masterBus, track: nil)
                        .background(Color.raised.opacity(0.45))
                    ForEach(Array(session.displayProject.tracks.enumerated()), id: \.element.id) { index, track in
                        rowSeam
                        phoneRow(index: index, track: track)
                    }
                    ForEach(Array((session.displayProject.audioTracks ?? []).enumerated()), id: \.element.id) { lane, track in
                        rowSeam
                        MixerAudioStrip(session: session, track: track, lane: lane, height: 0, tight: false, row: true)
                    }
                }
                .background(Color.panel)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.outline.opacity(contrast == .increased ? 1 : 0.8), lineWidth: 1)
                }
                MasterSpectrum(audio: session.audio)
                deskFootnote
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 18)
            .disabled(session.performance.replaying)
        }
        .scrollEdgeEffectStyle(.hard, for: .vertical)
        .accessibilityIdentifier("mixer.list")
    }

    private var rowSeam: some View {
        Rectangle().fill(Color.outline.opacity(contrast == .increased ? 1 : 0.6)).frame(height: 1).padding(.horizontal, 12)
            .accessibilityHidden(true)
    }

    /// 66 · «Снять все соло»: every solo off in one Undo; dimmed while nothing is soloed.
    private var unsoloAllButton: some View {
        let soloed = MixSolo.count(session.displayProject)
        return Button { session.unsoloAll() } label: {
            Label(TransportText.string("Unsolo all"), systemImage: "speaker.wave.2")
                .font(.caption.weight(.semibold))
                .foregroundStyle(soloed > 0 ? Color.studioText : Color.muted)
                .frame(minHeight: 44).padding(.horizontal, 10)
                .background(Color.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: StudioMetrics.controlRadius, style: .continuous))
        }
        .buttonStyle(StudioQuietButtonStyle())
        .disabled(soloed == 0 || session.performance.contextActive)
        .accessibilityIdentifier("mixer.unsolo-all")
    }

    /// 66 · One channel as a row: its name (the menu), sound and level on top; the level fader, EQ, pan, mute and solo
    /// below. The master has its studio mix and output instead of a sound, pan and switches.
    private func phoneRow(index: Int, track: Track?) -> some View {
        let color = track.map { Color.track($0) } ?? .mint
        let gain = track?.gain ?? session.displayProject.master
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                channelHeading(track: track, color: color)
                    .frame(maxWidth: .infinity, minHeight: 44)
                soundSlot(track: track, color: color)
                    .frame(width: 112)
                gainReadout(index: index, gain: gain, color: color, narrow: true)
                    .frame(width: 84)
            }
            HStack(spacing: 6) {
                MixerRowFader(gain: gain, audio: session.audio, meter: .bus(index), color: color,
                              label: track?.displayName ?? NSLocalizedString("Master", comment: "Master channel"),
                              identifier: "mixer.fader.\(index)",
                              set: { value in setGain(index, value) },
                              began: { session.mixerGesture = false; activeFader = index },
                              ended: { finishGesture() })
                    .frame(maxWidth: .infinity)
                if advanced { eqButton(track).frame(width: 52) }
                if let track {
                    LuzKnob(title: "Pan", value: panBinding(index), range: -1...1, defaultValue: 0, detents: [0], bipolar: true, tint: color,
                            format: { v in abs(v) < 0.01 ? "C" : v < 0 ? "L\(Int((-v * 50).rounded()))" : "R\(Int((v * 50).rounded()))" },
                            onEditingChanged: { _ in session.mixerGesture = false }, identifier: "mixer.pan.\(index)", size: 40, showsTitle: false, spokenValue: SpokenLevel.pan)
                    HStack(spacing: 6) { switchPair(index: index, track: track, color: color) }
                        .frame(width: 94)
                } else {
                    outputState.frame(width: 94)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            // The row's free space: a long press opens the details (the controls keep their own touches).
            Color.clear.contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 0.45) { openDetails(index) }
        }
        .popover(isPresented: Binding(get: { details == index }, set: { open in if !open, details == index { details = nil } }),
                 arrowEdge: .top) {
            channelDetails(index: index, track: track)
                .presentationCompactAdaptation(.popover)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mixer.strip.\(index)")
    }

    private func openDetails(_ index: Int) {
        guard !session.performance.contextActive else { return }
        finishGesture(); details = index; Luz.Haptics.selection()
    }

    private func panText(_ value: Double) -> String {
        abs(value) < 0.01 ? "C" : value < 0 ? "L\(Int((-value * 50).rounded()))" : "R\(Int((value * 50).rounded()))"
    }

    /// 66 · Level back to 0 dB, and pan to the centre (the double tap's reset, as a menu item and in the details).
    private func resetChannel(_ index: Int, pan: Bool) {
        finishGesture()
        session.mixerImmediate { project in
            if index == masterBus { project.master = 0; return }
            guard project.tracks.indices.contains(index) else { return }
            project.tracks[index].gain = 0
            if pan { project.tracks[index].pan = 0 }
        }
        finishGesture()
        Luz.Haptics.selection()
    }

    /// 66 · A channel's details (the popover from a long press on its row, or "Details…"): its level and pan with
    /// their resets, mute and solo, the reverb send and drive; for the master, its level and "Unsolo all".
    private func channelDetails(index: Int, track: Track?) -> some View {
        let color = track.map { Color.track($0) } ?? .mint
        let gain = track?.gain ?? session.displayProject.master
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: track.map { roleSymbol($0.role) } ?? "speaker.wave.2.fill").foregroundStyle(color).accessibilityHidden(true)
                Text(verbatim: track?.displayName ?? NSLocalizedString("Master", comment: "Master channel")).font(.headline).lineLimit(1)
                Spacer(minLength: 12)
                Text(verbatim: gain <= -61 ? "−∞ dB" : String(format: "%.1f dB", gain)).font(.callout.monospacedDigit()).foregroundStyle(color)
            }
            .accessibilityElement(children: .combine)
            if let track {
                Toggle("Mute", isOn: Binding(get: { session.displayProject.tracks.indices.contains(index) && session.displayProject.tracks[index].mute },
                                             set: { value in session.mixerImmediate { if $0.tracks.indices.contains(index) { $0.tracks[index].mute = value } } }))
                    .accessibilityIdentifier("mixer.details.mute")
                Toggle("Solo", isOn: Binding(get: { session.displayProject.tracks.indices.contains(index) && session.displayProject.tracks[index].solo },
                                             set: { value in session.mixerImmediate { if $0.tracks.indices.contains(index) { $0.tracks[index].solo = value } } }))
                    .accessibilityIdentifier("mixer.details.solo")
                detailRow("Pan") { Text(verbatim: panText(track.pan)).foregroundStyle(Color.muted) }
                let dynamics = track.dynamics ?? TrackDynamics()
                // 84: outside a form a picker shows its value alone ("Off", "Off"): the row names it.
                detailRow("Reverb send") {
                    Picker("Reverb send", selection: Binding(get: { dynamics.reverbSend }, set: { send in setDynamics(track.id) { $0.reverbSend = send } })) {
                        Text("Off").tag(0.0); Text("Small").tag(0.15); Text("Medium").tag(0.3); Text("Large").tag(0.5)
                    }
                    .labelsHidden().accessibilityIdentifier("mixer.details.reverb")
                }
                detailRow("Drive") {
                    Picker("Drive", selection: Binding(get: { dynamics.drive }, set: { amount in setDynamics(track.id) { $0.drive = amount } })) {
                        Text("Off").tag(0.0); Text("Light").tag(0.3); Text("Heavy").tag(0.7)
                    }
                    .labelsHidden().accessibilityIdentifier("mixer.details.drive")
                }
                Button(TransportText.string("Center pan"), systemImage: "arrow.left.and.right") {
                    finishGesture(); session.mixerImmediate { if $0.tracks.indices.contains(index) { $0.tracks[index].pan = 0 } }; Luz.Haptics.selection()
                }
                .disabled(abs(track.pan) < 0.01)
                .accessibilityIdentifier("mixer.details.center-pan")
            } else {
                Button(TransportText.string("Unsolo all"), systemImage: "speaker.wave.2") { session.unsoloAll() }
                    .disabled(!MixSolo.any(session.displayProject))
                    .accessibilityIdentifier("mixer.details.unsolo-all")
            }
            Button(TransportText.string("Reset to 0 dB"), systemImage: "arrow.counterclockwise") { resetChannel(index, pan: false) }
                .disabled(gain == 0)
                .accessibilityIdentifier("mixer.details.reset-level")
        }
        .padding(16)
        // 84: one width, so the popover and this view do not settle their widths between them (see `detailRow`).
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
        .tint(color)
        .disabled(session.performance.contextActive)
        // A name on a bare stack replaces the names inside it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mixer.details")
    }

    /// 84: a name on the left, its value or list on the right. With `LabeledContent` in this popover the app stopped answering
    /// when the details opened (iOS 26 simulator, `testPhoneMixerRowsUnsoloAllAndChannelDetails`).
    private func detailRow(_ title: LocalizedStringKey, @ViewBuilder _ value: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(title).accessibilityHidden(title != "Pan")
            Spacer(minLength: 0)
            value()
        }
        .frame(minHeight: 34)
        .accessibilityElement(children: title == "Pan" ? .combine : .contain)
    }

    private var consoleSeam: some View {
        Rectangle().fill(Color.outline.opacity(contrast == .increased ? 1 : 0.6))
            .frame(width: 1)
            .padding(.vertical, 12)
            .accessibilityHidden(true)
    }

    private var deskFootnote: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "waveform.path")
                .font(.system(.subheadline, weight: .medium))
                .foregroundStyle(Color.mint)
                .padding(.top, 2)
                .accessibilityHidden(true)
            Text("A little space goes a long way.\nKeep the master below the red.")
                .font(.caption)
                .foregroundStyle(Color.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// `tight`: compact height; the per-track sound slot moves out (it stays on the Jam
    /// screen and the grid's track labels) and the pan row is shorter.
    private func channel(index: Int, track: Track?, height: CGFloat, tight: Bool = false, narrow: Bool = false) -> some View {
        let color = track.map { Color.track($0) } ?? .mint
        let gain = track?.gain ?? session.displayProject.master
        return VStack(spacing: 0) {
            channelHeading(track: track, color: color)
                .frame(height: 34)
            if !tight {
                soundSlot(track: track, color: color)
                    .frame(height: 56)
            }
            if advanced { eqButton(track) }
            gainReadout(index: index, gain: gain, color: color, narrow: narrow)
                .padding(.vertical, tight ? 0 : 4)
            fader(index: index, track: track, gain: gain, color: color)
                .padding(.vertical, tight ? 4 : 8)
            panSlot(index: index, track: track, color: color)
                .frame(height: tight ? 66 : 84)
            if let track {
                channelSwitches(index: index, track: track, color: color, narrow: narrow)
            } else {
                outputState.frame(height: 44)
            }
        }
        .padding(.horizontal, 9)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .frame(height: height)
    }

    @ViewBuilder private func channelHeading(track: Track?, color: Color) -> some View {
        if let track {
            // I39: the heading opens a menu to lock the part against generators and phrase edits.
            Menu {
                // U30 menu: track — Listen · Rename · Duplicate · Colour · … · Delete (last, red).
                Button(track.solo ? "Stop hearing it alone" : "Hear it alone", systemImage: "headphones") {
                    let id = track.id
                    session.mixerEdit { p in if let i = p.tracks.firstIndex(where: { $0.id == id }) { p.tracks[i].solo.toggle() } }
                }.accessibilityIdentifier("mixer.track.listen")
                Button("Rename…", systemImage: "pencil") { renameText = track.displayName; renamingTrack = track.id }
                    .accessibilityIdentifier("mixer.track.rename")
                // 66 · The details popover (also a long press on the row) and the double tap's reset, as menu items.
                if !tablet.layout.isTablet, let index = session.displayProject.tracks.firstIndex(where: { $0.id == track.id }) {
                    Button(TransportText.string("Details…"), systemImage: "info.circle") { openDetails(index) }
                        .accessibilityIdentifier("mixer.track.details")
                }
                Button(TransportText.string("Reset level and pan"), systemImage: "arrow.counterclockwise") {
                    if let index = session.displayProject.tracks.firstIndex(where: { $0.id == track.id }) { resetChannel(index, pan: true) }
                }
                .accessibilityIdentifier("mixer.track.reset")
                // 60: the session player of this track (group R).
                if let player = PlayerRole(trackRole: track.role) {
                    Button(PlayersText.string("Player…"), systemImage: "person.fill") { session.openPlayer(player) }.accessibilityIdentifier("mixer.track.player")
                }
                // 85: ghost notes, swing and the snare's place.
                if track.role == .drums {
                    Button("Groove…", systemImage: "waveform.path") { session.presentEditor(.drumTouch) }.accessibilityIdentifier("mixer.track.groove")
                }
                if track.role == .melody {
                    Button("Duplicate", systemImage: "plus.square.on.square") { session.duplicateMelody(track.id) }
                        .disabled(session.project.tracks.count >= masterBus).accessibilityIdentifier("mixer.track.duplicate")
                }
                // U47: a colour of your own for this track.
                Picker("Colour", selection: Binding(get: { track.color ?? -1 }, set: { value in
                    let id = track.id
                    session.edit { p in if let i = p.tracks.firstIndex(where: { $0.id == id }) { p.tracks[i].color = value < 0 ? nil : value } }
                })) {
                    Text("By role").tag(-1)
                    ForEach(Array(["Gold", "Coral", "Violet", "Mint", "Red"].enumerated()), id: \.offset) { index, name in Text(LocalizedStringKey(name)).tag(index) }
                }.accessibilityIdentifier("mixer.track.color")
                Button(track.locked == true ? "Unlock part" : "Lock part", systemImage: track.locked == true ? "lock.open" : "lock") {
                    let id = track.id
                    session.edit { p in if let i = p.tracks.firstIndex(where: { $0.id == id }) { p.tracks[i].locked = p.tracks[i].locked == true ? nil : true } }
                }
                if advanced {
                    Button("Automation…", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                        session.automationTrackID = track.id; session.presentEditor(.automation)
                    }
                    // Sends, drive, choke groups and the synth stay one level down so the menu stays short.
                    Menu("Effects", systemImage: "dial.medium") { dynamicsMenu(track) }
                }
                if track.role == .melody, session.project.tracks.filter({ $0.role == .melody }).count > 1 {
                    Button("Delete track", systemImage: "trash", role: .destructive) { session.deleteMelody(track.id) }
                        .accessibilityIdentifier("mixer.track.delete")
                }
                // U30 end
            } label: { headingLabel(track: track, color: color) }
                .accessibilityIdentifier("mixer.track-menu.\(track.role.rawValue)")
                .disabled(session.performance.contextActive)
        } else {
            // I59: a look-ahead limiter keeps the master under −1 dBFS (live and export).
            Menu {
                // 58: one room, glue and the limiter, compared at equal loudness.
                Button("Studio mix…", systemImage: "music.note.house") { session.openStudioMix() }
                    .accessibilityIdentifier("mixer.master.studio")
                Toggle("Limiter at −1 dBFS", isOn: Binding(get: { session.project.masterFX?.limiter == true }, set: { on in
                    session.edit { p in var fx = p.masterFX ?? MasterFX(); fx.limiter = on ? true : nil; p.masterFX = fx }
                }))
                // I33: the space the reverb sends go into.
                Picker("Reverb space", selection: Binding(get: { session.project.masterFX?.space?.rawValue ?? 0 }, set: { value in
                    session.edit { p in var fx = p.masterFX ?? MasterFX(); fx.space = ReverbSpace(rawValue: value); p.masterFX = fx }
                })) {
                    Text("Classic").tag(0)
                    ForEach(ReverbSpace.allCases, id: \.self) { space in Text(LocalizedStringKey(space.title)).tag(space.rawValue) }
                }
                // 61 · M: "Prepare for release…" became mastering 2.0 (design §5.1).
                Button(MasterCopy.key("Mastering…"), systemImage: "gauge.with.dots.needle.67percent") { session.presentEditor(.master) }
                    .accessibilityIdentifier("mixer.master.mastering")
                // I58: a starting mix by role (one Undo).
                Button("Balance by role", systemImage: "slider.horizontal.3") { session.mixerImmediate { RoleBalance.apply(to: &$0) } }
                // 66 · «Снять все соло» and the master's reset as menu items (guidelines report).
                Button(TransportText.string("Unsolo all"), systemImage: "speaker.wave.2") { session.unsoloAll() }
                    .disabled(!MixSolo.any(session.displayProject))
                    .accessibilityIdentifier("mixer.master.unsolo-all")
                Button(TransportText.string("Reset master level"), systemImage: "arrow.counterclockwise") { resetChannel(masterBus, pan: false) }
                    .accessibilityIdentifier("mixer.master.reset")
                if !tablet.layout.isTablet {
                    Button(TransportText.string("Details…"), systemImage: "info.circle") { openDetails(masterBus) }
                        .accessibilityIdentifier("mixer.master.details")
                }
                // 54: AUv3 effects after the mix and instrument plugins.
                Button("Plugins…", systemImage: "puzzlepiece.extension") { session.presentEditor(.plugins) }.accessibilityIdentifier("mixer.plugins")
            } label: { headingLabel(track: nil, color: color) }
                .accessibilityIdentifier("mixer.master-menu")
                .disabled(session.performance.contextActive)
        }
    }

    /// I5 · I56 · I57: per-part colour and dynamics, each one undoable edit.
    @ViewBuilder private func dynamicsMenu(_ track: Track) -> some View {
        let value = track.dynamics ?? TrackDynamics()
        if track.role == .drums {
            Toggle("Hats choke each other", isOn: Binding(get: { value.chokeGroups.contains([2, 3]) }, set: { on in
                setDynamics(track.id) { d in d.chokeGroups.removeAll { $0 == [2, 3] }; if on { d.chokeGroups.append([2, 3]) } }
            }))
            Toggle("Crash and ride choke each other", isOn: Binding(get: { value.chokeGroups.contains([9, 10]) }, set: { on in
                setDynamics(track.id) { d in d.chokeGroups.removeAll { $0 == [9, 10] }; if on { d.chokeGroups.append([9, 10]) } }
            }))
        } else {
            Picker("Duck under the kick", selection: Binding(get: { value.sidechainDB }, set: { db in setDynamics(track.id) { $0.sidechainDB = db } })) {
                Text("Off").tag(0.0)
                ForEach([3.0, 6.0, 9.0, 12.0], id: \.self) { db in Text(String(format: NSLocalizedString("%.0f dB", comment: "Sidechain depth"), db)).tag(db) }
            }
        }
        Picker("Reverb send", selection: Binding(get: { value.reverbSend }, set: { send in setDynamics(track.id) { $0.reverbSend = send } })) {
            Text("Off").tag(0.0); Text("Small").tag(0.15); Text("Medium").tag(0.3); Text("Large").tag(0.5)
        }
        if track.role != .drums {
            Button("Synth…", systemImage: "waveform.path") { synthTrack = SynthTarget(id: track.id) }
        }
        Picker("Drive", selection: Binding(get: { value.drive }, set: { amount in setDynamics(track.id) { $0.drive = amount } })) {
            Text("Off").tag(0.0); Text("Light").tag(0.3); Text("Heavy").tag(0.7)
        }
        Picker("Bit depth", selection: Binding(get: { value.crushBits }, set: { bits in setDynamics(track.id) { $0.crushBits = bits } })) {
            Text("Off").tag(0); Text("12-bit").tag(12); Text("8-bit").tag(8)
        }
    }

    private func setDynamics(_ id: UUID, _ change: @escaping (inout TrackDynamics) -> Void) {
        session.edit { p in
            guard let i = p.tracks.firstIndex(where: { $0.id == id }) else { return }
            var d = p.tracks[i].dynamics ?? TrackDynamics()
            change(&d)
            p.tracks[i].dynamics = d.isNeutral ? nil : d
        }
    }

    private func headingLabel(track: Track?, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: track.map { roleSymbol($0.role) } ?? "speaker.wave.2.fill")
                .font(.system(.caption, weight: .semibold))
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(track?.displayName ?? NSLocalizedString("Master", comment: "Master channel"))
                .font(.system(.caption, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { if let track, !session.performance.contextActive { renameText = track.displayName; renamingTrack = track.id } }
            if track?.locked == true {
                Image(systemName: "lock.fill").font(.system(.caption2, weight: .semibold)).foregroundStyle(Color.muted)
                    .accessibilityLabel("Locked")
            }
            if let track, let index = session.displayProject.tracks.firstIndex(where: { $0.id == track.id }) {
                SoundingDot(session: session, track: index, color: color)
            }
        }
        .overlay(alignment: .topLeading) {
            Capsule().fill(color).frame(width: 20, height: 2).offset(y: -5)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func soundSlot(track: Track?, color: Color) -> some View {
        if let track {
            TrackSoundButton(session: session, trackID: track.id, compact: true)
        } else {
            // 58: the decorative "STEREO OUT" box became the studio mix button (same size, so the
            // strips keep their layout). On a short screen this row hides and the master menu has it.
            StudioMixButton(session: session)
        }
    }

    private func eqButton(_ track:Track?)->some View {
        Button {
            finishGesture()
            equalizer=track.map{.track($0.id)} ?? .master
        } label:{
            Label("EQ",systemImage:"slider.horizontal.3")
                .font(.caption.weight(.semibold)).frame(maxWidth:.infinity,minHeight:44)
        }
        .buttonStyle(StudioQuietButtonStyle())
        .foregroundStyle(Color.mint)
        .disabled(session.performance.contextActive)
        .accessibilityLabel("Parametric EQ")
        .accessibilityValue(Text(track?.displayName ?? NSLocalizedString("Master",comment:"Mixer channel")))
        .accessibilityIdentifier("mixer.eq."+(track?.id.uuidString ?? "master"))
    }

    private func gainReadout(index: Int, gain: Double, color: Color, largeType: Bool = false, narrow: Bool = false) -> some View {
        Button {
            finishGesture()
            setGain(index, 0)
            finishGesture()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: gain <= -61 ? "−∞" : String(format: "%.1f", gain))
                    .font(largeType ? .headline.monospaced() : .system(.title3, design: .monospaced, weight: .medium))
                    .monospacedDigit()
                    .minimumScaleFactor(narrow ? 0.7 : 1)
                Text("dB")
                    .font(largeType ? .caption : .system(.caption2, design: .monospaced, weight: .medium))
                    .foregroundStyle(Color.muted)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.ink, in: RoundedRectangle(cornerRadius:8,style:.continuous))
            .overlay {
                RoundedRectangle(cornerRadius:8,style:.continuous)
                    .stroke(Color.outline.opacity(contrast == .increased ? 1 : 0.65), lineWidth: 0.75)
            }
        }
        .buttonStyle(StudioQuietButtonStyle())
        .accessibilityLabel("\(gain, specifier: "%.1f") decibels. Tap to reset.")
        .accessibilityIdentifier("mixer.reset.\(index)")
    }

    private func fader(index: Int, track: Track?, gain: Double, color: Color) -> some View {
        MixerFaderFace(gain: gain, audio: session.audio, meter: .bus(index), color: color,
                       active: activeFader == index, increasedContrast: contrast == .increased)
            .contentShape(Rectangle())
            .overlay {
                GeometryReader { geometry in
                    Color.clear.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if activeFader != index {
                                    session.mixerGesture = false
                                    activeFader = index
                                    dragStartGain = gain
                                    dragScale = TabletPointer.faderScale(tablet)
                                }
                                let travel = max(1, geometry.size.height - 32)
                                // Luz: relative drag; the cap never jumps to the finger. 61 · I: ⌥ on iPad, ×0.1.
                                var target = min(6, max(-61, (dragStartGain ?? gain) - Double(value.translation.height / travel) * 67 * dragScale))
                                // Luz detent: 0 dB catches the cap and ticks once.
                                if abs(target) < 0.75 { target = 0 }
                                if (target == 0) != (gain == 0) && target == 0 { Luz.Haptics.selection() }
                                setGain(index, target)
                            }
                            .onEnded { _ in dragStartGain = nil; finishGesture() })
                        .simultaneousGesture(TapGesture(count: 2).onEnded {
                            finishGesture(); setGain(index, 0); finishGesture(); Luz.Haptics.selection()
                        })
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(track?.displayName ?? NSLocalizedString("Master", comment: "Master channel"))
            .accessibilityValue(Text(verbatim: SpokenLevel.decibels(gain)))
            .accessibilityAdjustableAction { direction in
                finishGesture()
                setGain(index, min(6, max(-61, gain + (direction == .increment ? 1 : -1))))
                finishGesture()
            }
            // 66 · The double tap's reset for VoiceOver (guidelines report).
            .accessibilityAction(named: Text(TransportText.string("Reset to 0 dB"))) {
                finishGesture(); setGain(index, 0); finishGesture()
            }
            .accessibilityIdentifier("mixer.fader.\(index)")
    }

    @ViewBuilder private func panSlot(index: Int, track: Track?, color: Color) -> some View {
        if let track {
            VStack(spacing: 0) {
                Text("Pan")
                    .font(.system(.caption2, weight: .medium))
                    .foregroundStyle(Color.muted)
                    .accessibilityHidden(true)
                // Luz: a bipolar knob with a centre detent and double-tap reset.
                LuzKnob(title: "Pan", value: panBinding(index), range: -1...1, defaultValue: 0, detents: [0], bipolar: true, tint: color,
                        format: { v in abs(v) < 0.01 ? "C" : v < 0 ? "L\(Int((-v * 50).rounded()))" : "R\(Int((v * 50).rounded()))" },
                        onEditingChanged: { _ in session.mixerGesture = false }, identifier: "mixer.pan.\(index)", size: 44, showsTitle: false, spokenValue: SpokenLevel.pan)
            }
        } else {
            Text("L  ·  R")
                .font(.system(.caption2, design: .monospaced, weight: .medium))
                .foregroundStyle(Color.muted)
        }
    }

    /// 61 · I: `narrow` (an iPad strip under 120 pt) stacks M over S, so each key keeps 44 pt.
    @ViewBuilder private func channelSwitches(index: Int, track: Track, color: Color, narrow: Bool = false) -> some View {
        if narrow {
            VStack(spacing: 6) { switchPair(index: index, track: track, color: color) }
        } else {
            HStack(spacing: 6) { switchPair(index: index, track: track, color: color) }
        }
    }

    @ViewBuilder private func switchPair(index: Int, track: Track, color: Color) -> some View {
        // Luz: mute reads as "off" (light on lifted), solo lights in the track colour.
        channelSwitch(title: "M", active: track.mute, color: .studioText) {
            session.mixerImmediate { $0.tracks[index].mute.toggle() }
        }
        .accessibilityLabel("Mute \(track.displayName)")
        .accessibilityIdentifier("mixer.mute.\(index)")
        .accessibilityValue(LocalizedStringKey(track.mute ? "On" : "Off"))
        channelSwitch(title: "S", active: track.solo, color: color) {
            session.mixerImmediate { $0.tracks[index].solo.toggle() }
        }
        .accessibilityLabel("Solo \(track.displayName)")
        .accessibilityIdentifier("mixer.solo.\(index)")
        .accessibilityValue(LocalizedStringKey(track.solo ? "On" : "Off"))
    }

    /// 61 · I: ⌘I on the iPad shell closes the open panel, or opens the master's EQ in the inspector.
    private func tabletRequest(_ old: TabletRequests, _ new: TabletRequests) {
        guard new.inspector != old.inspector, tablet.inspectorIsColumn else { return }
        if equalizer != nil || synthTrack != nil { equalizer = nil; synthTrack = nil } else { finishGesture(); equalizer = .master }
    }

    private func channelSwitch(title: LocalizedStringKey, active: Bool, color: Color,
                               action: @escaping () -> Void) -> some View {
        Button { action(); Luz.Haptics.selection() } label: {
            // Luz lit toggle: a latching key that glows in the track colour when on.
            Text(title)
                .font(.system(.footnote, design: .monospaced, weight: .semibold))
                .foregroundStyle(active ? Color.ink : Color.muted)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(active ? color : Color.ink, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous)
                        .stroke(active ? color : Color.outline.opacity(contrast == .increased ? 1 : 0.75), lineWidth: 1)
                }
                .shadow(color: color.opacity(active && contrast != .increased ? 0.5 : 0), radius: 6)
        }
        .buttonStyle(StudioQuietButtonStyle())
        .modifier(TabletHover()) // 66: the pointer's highlight on Mute and Solo (iPad only)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var outputState: some View { MasterOutputState(audio: session.audio) }

    private var accessibleMixer: some View {
        Form {
            Button("Palettes") { session.endHarmonyPreview(); session.sheet = .palettes }
                .accessibilityIdentifier("mixer.palettes").disabled(session.performance.contextActive)
            ForEach(Array(session.displayProject.tracks.enumerated()), id: \.element.id) { index, track in
                SwiftUI.Section(track.displayName) {
                    TrackSoundButton(session: session, trackID: track.id)
                    if advanced { eqButton(track) }
                    gainReadout(index: index, gain: track.gain, color: .track(track.role), largeType: true)
                    SteadySlider(gainBinding(of: track), in: -61...6, step: 1, ends: { session.mixerGesture = false })
                        .accessibilityLabel("Gain \(track.displayName)")
                    SteadySlider(panBinding(of: track), in: -1...1, ends: { session.mixerGesture = false })
                        .accessibilityLabel("Pan \(track.displayName)")
                        .accessibilityIdentifier("mixer.pan.\(index)")
                    Toggle("Mute", isOn: Binding(get: { session.displayProject.tracks[index].mute },
                                                 set: { value in session.mixerImmediate { $0.tracks[index].mute = value } }))
                        .accessibilityLabel("Mute \(track.displayName)")
                        .accessibilityIdentifier("mixer.mute.\(index)")
                    Toggle("Solo", isOn: Binding(get: { session.displayProject.tracks[index].solo },
                                                 set: { value in session.mixerImmediate { $0.tracks[index].solo = value } }))
                        .accessibilityLabel("Solo \(track.displayName)")
                        .accessibilityIdentifier("mixer.solo.\(index)")
                }
                .listRowBackground(Color.panel)
            }
            // 60: audio tracks, as in the strips.
            ForEach(Array((session.displayProject.audioTracks ?? []).enumerated()), id: \.element.id) { lane, track in
                SwiftUI.Section { MixerAudioRows(session: session, track: track, lane: lane) } header: { Text(verbatim: track.name) }
                    .listRowBackground(Color.panel)
            }
            SwiftUI.Section("Master") {
                Button { session.openStudioMix() } label: {
                    LabeledContent("Studio mix", value: NSLocalizedString(session.project.studioMix == nil ? "Off" : "On", comment: "Toggle value"))
                }
                .accessibilityIdentifier("mixer.studio").disabled(session.performance.contextActive)
                if advanced { eqButton(nil) }
                gainReadout(index: masterBus, gain: session.displayProject.master, color: .mint, largeType: true)
                SteadySlider(gainBinding(masterBus), in: -61...6, step: 1, ends: { session.mixerGesture = false })
                    .accessibilityLabel("Master gain")
            }
            .listRowBackground(Color.panel)
        }
        .scrollContentBackground(.hidden)
        .background(Color.ink)
        .tint(.mint)
        .disabled(session.performance.replaying)
    }

    private func gainBinding(_ index: Int) -> Binding<Double> {
        Binding(get: { index == masterBus ? session.displayProject.master : session.displayProject.tracks[index].gain },
                set: { setGain(index, $0) })
    }

    /// 85 · By the track itself: it may go away or move up under the finger (someone in the room deletes one, a pedal takes one back).
    private func gainBinding(of track: Track) -> Binding<Double> {
        Binding(get: { session.displayProject.tracks.first { $0.id == track.id }?.gain ?? track.gain }, set: { value in
            if let index = session.displayProject.tracks.firstIndex(where: { $0.id == track.id }) { setGain(index, value) }
        })
    }

    private func panBinding(of track: Track) -> Binding<Double> {
        Binding(get: { session.displayProject.tracks.first { $0.id == track.id }?.pan ?? track.pan }, set: { value in
            if let index = session.displayProject.tracks.firstIndex(where: { $0.id == track.id }) { panBinding(index).wrappedValue = value }
        })
    }

    private func panBinding(_ index: Int) -> Binding<Double> {
        Binding(get: { session.displayProject.tracks[index].pan },
                set: { value in session.mixerEdit { $0.tracks[index].pan = value }; session.captureAutomation(track: index, .pan, value: value) })
    }

    private func roleSymbol(_ role: TrackRole) -> String {
        switch role {
        case .harmony: return "pianokeys"
        case .drums: return "square.grid.2x2.fill"
        case .bass: return "waveform"
        case .melody: return "music.note"
        }
    }

    private func finishGesture() {
        activeFader = nil
        session.mixerGesture = false
    }

    private func setGain(_ index: Int, _ value: Double) {
        session.mixerEdit { project in
            if index == masterBus { project.master = value }
            else { project.tracks[index].gain = value }
        }
        if index < masterBus { session.captureAutomation(track: index, .level, value: max(-60, value)) }
    }
}

/// The ruler describes fader gain. The adjacent meter reads only the engine's output.
private struct MixerFaderFace: View {
    let gain: Double
    let audio: AudioController
    let meter: EngineMeter
    let color: Color
    let active: Bool
    let increasedContrast: Bool
    private let ticks: [Double] = [6, 0, -12, -24, -36, -48, -61]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let travel = max(1, geometry.size.height - 32)
            let railX = max(55, geometry.size.width * 0.56)
            let capY = 16 + CGFloat((6 - min(6, max(-61, gain))) / 67) * travel
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius:4,style:.continuous)
                    .fill(Color.ink)
                    .frame(width: 8, height: travel + 8)
                    .overlay { RoundedRectangle(cornerRadius:4,style:.continuous).stroke(Color.outline.opacity(0.5), lineWidth: 0.75) }
                    .position(x: railX, y: geometry.size.height / 2)
                ForEach(ticks, id: \.self) { value in
                    rulerMark(value, y: 16 + CGFloat((6 - value) / 67) * travel)
                }
                EngineMeterLights(audio: audio, meter: meter, color: color, increasedContrast: increasedContrast, height: travel)
                    .frame(width: 7, height: travel)
                    .position(x: geometry.size.width - 5, y: geometry.size.height / 2)
                faderCap.position(x: railX, y: capY)
            }
        }
    }

    private func rulerMark(_ value: Double, y: CGFloat) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: value == -61 ? "−∞" : value > 0 ? "+\(Int(value))" : "\(Int(value))")
                .font(.system(size: 11, weight: value == 0 ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(value == 0 ? Color.studioText : Color.muted)
                .frame(width: 23, alignment: .trailing)
            Rectangle().fill(value == 0 ? color : Color.muted.opacity(increasedContrast ? 1 : 0.65))
                .frame(width: value == 0 ? 9 : 5, height: 1)
        }
        .frame(height: 12)
        .offset(y: y - 6)
    }

    private var faderCap: some View {
        // Luz fader: a fat capsule cap with a lit centre line in the track colour.
        Capsule(style: .continuous)
            .fill(LinearGradient(colors: [Color.lifted, Color.raised], startPoint: .top, endPoint: .bottom))
            .frame(width: 40, height: 28)
            .overlay {
                Capsule().fill(color).frame(width: 26, height: active ? 3 : 2)
                    .shadow(color: color.opacity(active && !increasedContrast ? 0.8 : 0), radius: 4)
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(active ? color : Color.outline.opacity(increasedContrast ? 1 : 0.9), lineWidth: active || increasedContrast ? 1.5 : 0.75)
            }
            .overlay(alignment: .top) {
                if !increasedContrast { Capsule().fill(Color.studioText.opacity(0.18)).frame(width: 24, height: 1).padding(.top, 2) }
            }
            .shadow(color: .black.opacity(active ? 0.45 : 0.3), radius: active ? 6 : 3, y: active ? 4 : 2)
            .scaleEffect(active && !reduceMotion ? 1.06 : 1)
            .animation(reduceMotion ? nil : Luz.Motion.snap, value: active)
    }
}

/// LED segments with a held peak; colours change at -12 and -3 dBFS. 84: the meters read the engine themselves (`EngineMeter`), so the Mixer
/// with its menus, knobs and faders is not drawn thirty times a second.
private struct EngineMeterLights: View {
    let audio: AudioController
    let meter: EngineMeter
    let color: Color
    let increasedContrast: Bool
    let height: CGFloat
    private static let segments = 24

    var body: some View {
        let level = meter.level(audio), peak = meter.peak(audio), count = Self.segments
        let lit = Int((CGFloat(min(1, max(0, level))) * CGFloat(count)).rounded(.up))
        let held = min(count - 1, max(0, Int((CGFloat(min(1, max(0, peak))) * CGFloat(count)).rounded(.up)) - 1))
        VStack(spacing: 1.5) {
            ForEach((0..<count).reversed(), id: \.self) { segment in
                let fraction = Double(segment + 1) / Double(count)
                let hue: Color = fraction > 0.92 ? .record : fraction > 0.75 ? .harmony : color
                RoundedRectangle(cornerRadius:1.5,style:.continuous)
                    .fill(segment < lit || (peak > 0.01 && segment == held) ? hue : Color.ink)
                    .opacity(segment < lit || (peak > 0.01 && segment == held) ? 1 : (increasedContrast ? 1 : 0.8))
            }
        }
        .frame(height: height)
        .padding(1.5)
        .background(Color.ink, in: Capsule())
        .overlay { Capsule().stroke(Color.outline.opacity(increasedContrast ? 1 : 0.65), lineWidth: 0.75) }
        .accessibilityHidden(true)
    }
}

/// The thin line under a row's fader.
private struct EngineMeterLine: View {
    let audio: AudioController
    let meter: EngineMeter
    let color: Color
    let width: CGFloat
    var body: some View {
        Capsule().fill(color).frame(width: max(0, width * CGFloat(min(1, max(0, meter.level(audio))))), height: 2)
            .padding(.leading, 7).offset(y: 9).accessibilityHidden(true)
    }
}

/// OUT, or CLIP while the master's peak stands at the top.
private struct MasterOutputState: View {
    let audio: AudioController
    var body: some View {
        let clipped = EngineMeter.bus(masterBus).level(audio) >= 0.98
        HStack(spacing: 5) {
            Circle().fill(clipped ? Color.record : Color.mint).frame(width: 5, height: 5)
                .accessibilityHidden(true)
            Text(LocalizedStringKey(clipped ? "CLIP" : "OUT"))
                .font(.system(.caption2, design: .monospaced, weight: .semibold))
                .foregroundStyle(clipped ? Color.record : Color.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(Color.ink, in: RoundedRectangle(cornerRadius:8,style:.continuous))
    }
}

/// I64: one undoable master EQ and lead balance for a listening situation.
private struct MixPresetMenu: View {
    @Bindable var session: Session
    var body: some View {
        Menu {
            ForEach(MixPreset.allCases, id: \.self) { preset in
                Button { session.edit { $0 = try preset.applied(to: $0) } } label: {
                    Text(LocalizedStringKey(preset.title))
                }
            }
        } label: {
            Image(systemName: "dial.medium").font(.system(.body, weight: .medium))
                .frame(width: 44, height: 44)
                .background(Color.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: StudioMetrics.controlRadius, style: .continuous))
        }
        .accessibilityLabel("Mix presets").accessibilityIdentifier("mixer.mix-presets")
        .disabled(session.performance.contextActive)
    }
}

/// I63: a live master spectrum (30 Hz–16 kHz, 24 bands), drawn while audio plays.
struct MasterSpectrum: View {
    let audio: AudioController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.25 : 1.0 / 20, paused: !audio.playing)) { _ in
            let bands = audio.playing ? Spectrum.bands(audio.scope(2048), rate: audio.sampleRate) : [Float](repeating: -90, count: 24)
            Canvas { context, size in
                let width = size.width / CGFloat(bands.count)
                for (i, level) in bands.enumerated() {
                    let height = max(1, CGFloat((level + 72) / 72) * size.height)
                    let rect = CGRect(x: CGFloat(i) * width + 1, y: size.height - height, width: max(1, width - 2), height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(level > -6 ? Color.record : Color.mint.opacity(0.8)))
                }
            }
        }
        .frame(height: 44)
        .padding(.horizontal, 4)
        .background(Color.ink.opacity(0.7), in: RoundedRectangle(cornerRadius:Luz.Radius.cell,style:.continuous))
        .accessibilityElement()
        .accessibilityLabel("Master spectrum")
        .accessibilityIdentifier("mixer.spectrum")
    }
}

struct SynthTarget: Identifiable { let id: UUID }

/// I55: knobs for a melodic track's synth voice. Moving a knob is heard at
/// once; releasing it saves one undoable edit.
private struct SynthEditorView: View {
    @Bindable var session: Session
    let trackID: UUID
    @Environment(\.dismiss) private var dismiss
    /// 61 · I: in the iPad inspector column the panel closes itself (`luzPanel`); elsewhere `dismiss`.
    @Environment(\.luzPanelClose) private var panelClose
    @State private var patch = SynthPatch()
    /// 66 · The song as the sheet found it, for Cancel.
    @State private var opened: Project?
    private var index: Int? { session.project.tracks.firstIndex { $0.id == trackID } }
    private var track: Track? { index.map { session.project.tracks[$0] } }

    var body: some View {
        NavigationStack {
            Form {
                if let track {
                    Toggle("Use the synth", isOn: Binding(get: { track.synth != nil }, set: { on in commit(on ? patch : nil) }))
                        .accessibilityIdentifier("synth.enabled")
                    MIDILearningRow(session: session)
                    if track.synth != nil {
                        // I52: the knobs' own touch-and-hold menu competes with turning them, so the
                        // same choice is also a button here.
                        Menu {
                            ForEach([MIDIMapping.Target.synthCutoff, .synthResonance, .synthAttack, .synthRelease], id: \.self) { target in
                                MIDIAssignButton(session: session, target: target, trackID: trackID, named: true)
                            }
                        } label: { Label("Assign a MIDI knob", systemImage: "pianokeys.inverse").frame(minHeight: 44) }
                            .accessibilityIdentifier("synth.midi")
                    }
                    if track.instrumentSample != nil {
                        Text("This track plays an imported instrument. Choose a built-in sound to hear the synth.").font(.caption).foregroundStyle(Color.muted)
                    }
                    if track.synth != nil {
                        Section("Presets") {
                            ForEach(SynthPatch.presets, id: \.name) { preset in
                                Button(LocalizedStringKey(preset.name)) { patch = preset.patch; commit(patch) }.frame(minHeight: 44)
                            }
                        }
                        Section("Oscillator") {
                            Picker("Wave", selection: Binding(get: { patch.wave }, set: { patch.wave = $0; commit(patch) })) {
                                Text("Saw").tag(SynthPatch.Wave.saw); Text("Square").tag(SynthPatch.Wave.square); Text("Triangle").tag(SynthPatch.Wave.triangle)
                            }.pickerStyle(.segmented)
                        }
                        Section("Filter") {
                            HStack {
                                knob("Cutoff", \.cutoff, 0...1, default: 0.7, format: { String(format: "%.0f Hz", 80 * pow(200, $0)) })
                                knob("Resonance", \.resonance, 0...0.9, default: 0.2, format: { String(format: "%.0f%%", $0 / 0.9 * 100) })
                            }.frame(maxWidth: .infinity)
                        }
                        Section("Envelope") {
                            HStack {
                                knob("Attack", \.attack, 0.001...2, default: 0.01, format: seconds)
                                knob("Decay", \.decay, 0.01...3, default: 0.3, format: seconds)
                                knob("Sustain", \.sustain, 0...1, default: 0.7, format: { String(format: "%.0f%%", $0 * 100) })
                                knob("Release", \.release, 0.01...4, default: 0.3, format: seconds)
                            }.frame(maxWidth: .infinity)
                        }
                    }
                } else { Text("This track no longer exists.") }
            }
            .navigationTitle(track?.displayName ?? "")
            .navigationBarTitleDisplayMode(.inline)
            // 66 · HIG Sheets: an editing sheet. Cancel (leading) puts the sound back as the sheet found it, Done keeps it.
            // 66: as a sheet, Cancel and Done; in the iPad inspector column (`panelClose`), the column's own close only.
            .toolbar { if panelClose == nil { SheetEditButtons(session: session, opened: opened, prefix: "synth", close: { dismiss() }) } }
            .rememberingOpenedSong(session, in: $opened)
        }
        .onAppear { if let synth = track?.synth { patch = synth } }
        .onDisappear { session.midi.learning = nil; if let index { session.audio.previewSynth(track: index, session.project.tracks[index].synth) } }
    }

    private func seconds(_ value: Double) -> String { value < 1 ? String(format: "%.0f ms", value * 1000) : String(format: "%.2f s", value) }

    private func knob(_ title: LocalizedStringKey, _ key: WritableKeyPath<SynthPatch, Double>, _ range: ClosedRange<Double>, default initial: Double, format: @escaping (Double) -> String) -> some View {
        // Luz knob: heard while turning (preview), one Undo when released.
        LuzKnob(title: title, value: Binding(get: { patch[keyPath: key] }, set: { value in
            patch[keyPath: key] = value
            if let index { session.audio.previewSynth(track: index, patch) }
        }), range: range, defaultValue: initial, tint: Color.track(track?.role ?? .melody), format: format,
                onEditingChanged: { editing in if !editing { commit(patch) } })
            .frame(maxWidth: .infinity)
            // I52: touch and hold a knob → "Assign MIDI", then move a controller.
            .contextMenu { if let target = Self.midiTarget(key) { MIDIAssignButton(session: session, target: target, trackID: trackID) } }
    }

    static func midiTarget(_ key: WritableKeyPath<SynthPatch, Double>) -> MIDIMapping.Target? {
        switch key {
        case \SynthPatch.cutoff: .synthCutoff
        case \SynthPatch.resonance: .synthResonance
        case \SynthPatch.attack: .synthAttack
        case \SynthPatch.release: .synthRelease
        default: nil
        }
    }

    private func commit(_ value: SynthPatch?) {
        let id = trackID
        session.edit { p in if let i = p.tracks.firstIndex(where: { $0.id == id }) { p.tracks[i].synth = value } }
    }
}

/// U37 · Lights while the track has a note sounding at the playhead.
private struct SoundingDot: View {
    let session: Session
    let track: Int
    let color: Color
    var body: some View {
        let tick = Int(session.audio.tick)
        let lit = session.audio.playing && Self.sounding(session.audio.compiledNotes(session.displayProject), track: track, at: tick)
        Circle().fill(lit ? color : color.opacity(0.15)).frame(width: 7, height: 7)
            .transaction { $0.animation = nil }
            .accessibilityHidden(true)
    }

    /// Notes are sorted by start: find the last one that started, then look back one bar.
    static func sounding(_ notes: [CompiledNote], track: Int, at tick: Int) -> Bool {
        var low = 0, high = notes.count
        while low < high { let mid = (low + high) / 2; if notes[mid].tick <= tick { low = mid + 1 } else { high = mid } }
        var index = low - 1
        while index >= 0 && notes[index].tick > tick - barTicks {
            let note = notes[index]
            if note.track == track && tick < note.tick + max(90, note.duration) { return true }
            index -= 1
        }
        return false
    }
}

/// I52 · "Assign MIDI" on a knob: the next controller moved on a connected device controls it.
/// I52 · While a knob waits for a controller, the sheet itself says so and offers a way out
/// (the studio's toast sits under an open sheet).
struct MIDILearningRow: View {
    let session: Session
    var body: some View {
        if let target = session.midi.learning {
            VStack(alignment: .leading, spacing: 6) {
                Label("Move a knob on your MIDI controller", systemImage: "pianokeys.inverse").font(.callout.weight(.semibold))
                Text(LocalizedStringKey(target.title)).font(.caption).foregroundStyle(Color.muted)
                Button("Cancel learn") { session.midi.learning = nil; session.midi.learningTrack = nil }.frame(minHeight: 44)
                    .accessibilityIdentifier("midi.learning.cancel")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("midi.learning")
        }
    }
}

struct MIDIAssignButton: View {
    let session: Session
    let target: MIDIMapping.Target
    let trackID: UUID?
    /// In a list of targets the button names its control; on a single control it says "Assign MIDI".
    var named = false
    var body: some View {
        Button(named ? LocalizedStringKey(target.title) : "Assign MIDI", systemImage: "pianokeys.inverse") {
            if session.project.midi?.enabled != true {
                session.edit { p in var settings = p.midi ?? MIDISettings(); settings.enabled = true; p.midi = settings }
            }
            session.midi.learning = target
            session.midi.learningTrack = target.needsTrack ? trackID : nil
            session.showToast("Move a knob on your MIDI controller")
        }
        .accessibilityIdentifier("midi.assign.\(target.rawValue)")
    }
}

// MARK: - 60 · Audio strips (design §1.7; group A)

/// 60 · An audio track in the console: the mic glyph and name, the processing slot (opens the track's
/// inspector), the fader, pan, Mute and Solo. Mute and Solo are the same state as in Grid and on the
/// audio tracks screen. An instrument: no glass.
private struct MixerAudioStrip: View {
    @Bindable var session: Session
    let track: AudioTrack
    let lane: Int
    let height: CGFloat
    let tight: Bool
    /// 66 · A row of the phone's mixer instead of a strip.
    var row = false
    @State private var dragStart: Double?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if row { rowBody } else { stripBody }
    }

    /// 66 · The phone's row: name, processing and level on top; the level fader, pan, mute and solo below.
    private var rowBody: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                heading.frame(maxWidth: .infinity, minHeight: 44)
                processingSlot.frame(width: 112)
                Text(verbatim: track.gain <= -61 ? "−∞ dB" : String(format: "%.1f dB", track.gain))
                    .font(.system(.callout, design: .monospaced, weight: .medium)).foregroundStyle(Color.record)
                    .frame(width: 84, height: 44)
            }
            HStack(spacing: 6) {
                MixerRowFader(gain: track.gain, audio: session.audio, meter: .recording(lane), color: Color.record, label: track.name,
                              identifier: "mixer.audio-fader.\(lane)",
                              set: { value in setGain(value) },
                              began: { session.mixerGesture = false },
                              ended: { session.mixerGesture = false })
                    .frame(maxWidth: .infinity)
                LuzKnob(title: "Pan", value: Binding(get: { track.pan }, set: { value in session.mixerEdit { p in AudioTrackEditing.setMix(track.id, pan: value, in: &p) } }),
                        range: -1...1, defaultValue: 0, detents: [0], bipolar: true, tint: Color.record,
                        format: { v in abs(v) < 0.01 ? "C" : v < 0 ? "L\(Int((-v * 50).rounded()))" : "R\(Int((v * 50).rounded()))" },
                        onEditingChanged: { _ in session.mixerGesture = false }, identifier: "mixer.audio-pan.\(lane)", size: 40, showsTitle: false, spokenValue: SpokenLevel.pan)
                switches.frame(width: 94)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }

    private var stripBody: some View {
        VStack(spacing: 0) {
            heading.frame(height: 34)
            if !tight { processingSlot.frame(height: 56) }
            Text(verbatim: track.gain <= -61 ? "−∞ dB" : String(format: "%.1f dB", track.gain))
                .font(.system(.callout, design: .monospaced, weight: .medium)).foregroundStyle(Color.record)
                .frame(maxWidth: .infinity, minHeight: 44)
            fader.padding(.vertical, tight ? 4 : 8)
            pan.frame(height: tight ? 66 : 84)
            switches
        }
        .padding(.horizontal, 9).padding(.top, 12).padding(.bottom, 14)
        .frame(height: height)
    }

    private var heading: some View {
        HStack(spacing: 6) {
            Image(systemName: "mic.fill").font(.system(.caption, weight: .semibold)).foregroundStyle(Color.record).accessibilityHidden(true)
            Text(verbatim: track.name).font(.system(.caption, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("mixer.audio.\(lane)")
    }

    private var processingSlot: some View {
        Button { session.openAudioInspector(track.id) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(VocalCopy.text("Processing")).font(.caption2).foregroundStyle(Color.muted)
                Text(verbatim: ChainEditing.presetTitle(track.inserts)).font(.caption.weight(.semibold)).foregroundStyle(Color.studioText).lineLimit(2)
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).padding(.horizontal, 6)
            .background(Color.ink, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(StudioQuietButtonStyle())
        .disabled(session.performance.contextActive)
        .accessibilityLabel(Text(verbatim: VocalCopy.format("Processing · %@", ChainEditing.presetTitle(track.inserts))))
        .accessibilityIdentifier("mixer.audio.\(lane).fx")
    }

    private var fader: some View {
        MixerFaderFace(gain: track.gain, audio: session.audio, meter: .recording(lane), color: Color.record, active: dragStart != nil, increasedContrast: contrast == .increased)
            .contentShape(Rectangle())
            .overlay {
                GeometryReader { geometry in
                    Color.clear.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if dragStart == nil { session.mixerGesture = false; dragStart = track.gain }
                                let travel = max(1, geometry.size.height - 32)
                                var target = min(6, max(-61, (dragStart ?? track.gain) - Double(value.translation.height / travel) * 67))
                                if abs(target) < 0.75 { target = 0 }
                                setGain(target)
                            }
                            .onEnded { _ in dragStart = nil; session.mixerGesture = false })
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: track.name))
            .accessibilityValue(Text(verbatim: SpokenLevel.decibels(track.gain)))
            .accessibilityAdjustableAction { direction in
                session.mixerGesture = false
                setGain(min(6, max(-61, track.gain + (direction == .increment ? 1 : -1))))
                session.mixerGesture = false
            }
            .accessibilityAction(named: Text(TransportText.string("Reset to 0 dB"))) {
                session.mixerGesture = false; setGain(0); session.mixerGesture = false
            }
            .accessibilityIdentifier("mixer.audio-fader.\(lane)")
    }

    private var pan: some View {
        VStack(spacing: 0) {
            Text("Pan").font(.system(.caption2, weight: .medium)).foregroundStyle(Color.muted).accessibilityHidden(true)
            LuzKnob(title: "Pan", value: Binding(get: { track.pan }, set: { value in session.mixerEdit { p in AudioTrackEditing.setMix(track.id, pan: value, in: &p) } }),
                    range: -1...1, defaultValue: 0, detents: [0], bipolar: true, tint: Color.record,
                    format: { v in abs(v) < 0.01 ? "C" : v < 0 ? "L\(Int((-v * 50).rounded()))" : "R\(Int((v * 50).rounded()))" },
                    onEditingChanged: { _ in session.mixerGesture = false }, identifier: "mixer.audio-pan.\(lane)", size: 44, showsTitle: false, spokenValue: SpokenLevel.pan)
        }
    }

    private var switches: some View {
        HStack(spacing: 6) {
            key("M", on: track.mute, color: .studioText) { session.mixerImmediate { AudioTrackEditing.setMix(track.id, mute: !track.mute, in: &$0) } }
                .accessibilityLabel(Text(LocalizedStringKey(track.mute ? "Unmute" : "Mute")))
                .accessibilityValue(Text(LocalizedStringKey(track.mute ? "On" : "Off")))
                .accessibilityIdentifier("mixer.audio-mute.\(lane)")
            key("S", on: track.solo, color: Color.record) { session.mixerImmediate { AudioTrackEditing.setMix(track.id, solo: !track.solo, in: &$0) } }
                .accessibilityLabel("Solo")
                .accessibilityValue(Text(LocalizedStringKey(track.solo ? "On" : "Off")))
                .accessibilityIdentifier("mixer.audio-solo.\(lane)")
        }
    }

    private func key(_ title: String, on: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button { action(); Luz.Haptics.selection() } label: {
            Text(verbatim: title).font(.system(.footnote, design: .monospaced, weight: .semibold))
                .foregroundStyle(on ? Color.ink : Color.muted)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(on ? color : Color.ink, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous).stroke(on ? color : Color.outline.opacity(0.75), lineWidth: 1) }
        }
        .buttonStyle(StudioQuietButtonStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func setGain(_ value: Double) { session.mixerEdit { AudioTrackEditing.setMix(track.id, gain: value, in: &$0) } }
}

/// 66 · A channel's level as a horizontal fader for the phone's rows: the strips' −61…+6 dB travel, a 0 dB detent
/// that ticks once, a relative drag (the cap never jumps to the finger), and a double tap or the VoiceOver action
/// back to 0 dB. The thin line under the travel is the engine's meter.
private struct MixerRowFader: View {
    let gain: Double
    let audio: AudioController
    let meter: EngineMeter
    let color: Color
    let label: String
    let identifier: String
    let set: (Double) -> Void
    let began: () -> Void
    let ended: () -> Void
    @State private var origin: Double?
    @State private var scrolling = false
    @Environment(\.colorSchemeContrast) private var contrast

    private func unit(_ value: Double) -> CGFloat { CGFloat((min(6, max(-61, value)) + 61) / 67) }

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - 14)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.ink).frame(height: 6)
                    .overlay { Capsule().stroke(Color.outline.opacity(contrast == .increased ? 1 : 0.6), lineWidth: 0.75) }
                    .padding(.horizontal, 7)
                Capsule().fill(color.opacity(0.4)).frame(width: max(6, width * unit(gain)), height: 6).padding(.leading, 7)
                EngineMeterLine(audio: audio, meter: meter, color: color, width: width)
                Rectangle().fill(Color.muted).frame(width: 1, height: 16).offset(x: 7 + width * unit(0))
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.lifted)
                    .overlay { RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(origin == nil ? Color.outline : color, lineWidth: 1) }
                    .overlay { Rectangle().fill(color).frame(width: 2, height: 14) }
                    .frame(width: 14, height: 30)
                    .offset(x: width * unit(gain))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // Beside the list's scrolling, not instead of it: a drag that starts upright scrolls the rows and leaves the
            // level alone; one that starts sideways moves the level.
            .simultaneousGesture(DragGesture(minimumDistance: 6)
                .onChanged { value in
                    if origin == nil, !scrolling {
                        guard abs(value.translation.width) > abs(value.translation.height) else { scrolling = true; return }
                        origin = gain; began()
                    }
                    guard let origin else { return }
                    var target = min(6, max(-61, origin + Double(value.translation.width / width) * 67))
                    if abs(target) < 0.75 { target = 0 }
                    if target == 0 && gain != 0 { Luz.Haptics.selection() }
                    if target != gain { set(target) }
                }
                .onEnded { _ in
                    if origin != nil { ended() }
                    origin = nil; scrolling = false
                })
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                began(); if gain != 0 { set(0) }; ended(); Luz.Haptics.selection()
            })
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(Text(verbatim: "\(Int(gain)) dB"))
        .accessibilityAdjustableAction { direction in
            began(); set(min(6, max(-61, gain + (direction == .increment ? 1 : -1)))); ended()
        }
        .accessibilityAction(named: Text(TransportText.string("Reset to 0 dB"))) { began(); set(0); ended() }
        .accessibilityIdentifier(identifier)
    }
}

/// 60 · The same controls for accessibility text sizes (a form).
private struct MixerAudioRows: View {
    @Bindable var session: Session
    let track: AudioTrack
    let lane: Int

    var body: some View {
        Button { session.openAudioInspector(track.id) } label: {
            LabeledContent(VocalCopy.text("Processing"), value: ChainEditing.presetTitle(track.inserts))
        }
        .accessibilityIdentifier("mixer.audio.\(lane).fx")
        SteadySlider(Binding(get: { track.gain }, set: { value in session.mixerEdit { p in AudioTrackEditing.setMix(track.id, gain: value, in: &p) } }), in: -61...6, step: 1, ends: { session.mixerGesture = false })
            .accessibilityLabel(Text(verbatim: track.name)).accessibilityIdentifier("mixer.audio-fader.\(lane)")
        SteadySlider(Binding(get: { track.pan }, set: { value in session.mixerEdit { p in AudioTrackEditing.setMix(track.id, pan: value, in: &p) } }), in: -1...1, ends: { session.mixerGesture = false })
            .accessibilityLabel("Pan").accessibilityIdentifier("mixer.audio-pan.\(lane)")
        Toggle("Mute", isOn: Binding(get: { track.mute }, set: { value in session.mixerImmediate { p in AudioTrackEditing.setMix(track.id, mute: value, in: &p) } }))
            .accessibilityIdentifier("mixer.audio-mute.\(lane)")
        Toggle("Solo", isOn: Binding(get: { track.solo }, set: { value in session.mixerImmediate { p in AudioTrackEditing.setMix(track.id, solo: value, in: &p) } }))
            .accessibilityIdentifier("mixer.audio-solo.\(lane)")
    }
}
