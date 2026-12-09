import SwiftUI
import MusicDomain

/// Pocket beat layers: every pad that plays in the current drum pattern, with one-tap
/// Mute and Solo and a menu to clear that layer in this bar or the whole pattern.
/// Mute keeps the hits (playback and export skip them); clear removes them. Each action
/// is a single project edit, so one Undo restores it.
struct DrumLayersView: View {
    @Bindable var session: Session
    let pattern: Pattern?
    /// The bar the step editor shows; nil in Pads mode (whole pattern).
    let bar: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var trackIndex: Int? { session.project.tracks.firstIndex { $0.role == .drums } }
    private var track: Track? { trackIndex.map { session.project.tracks[$0] } }
    private var layers: [DrumLayers.Layer] { DrumLayers.layers(in: pattern, track: track) }
    private var locked: Bool { session.performance.contextActive || session.recording || session.armed }

    /// "Take 2", or "Fill 3" / "Comp 4" for generated takes.
    static func title(_ take: DrumTakes.Summary) -> LocalizedStringKey {
        switch take.label { case "Fill": "Fill \(take.number)"; case "Comp": "Comp \(take.number)"; case "Beatbox": "Beatbox \(take.number)"; default: "Take \(take.number)" }
    }

    var body: some View {
        let layers = layers
        let takes = DrumTakes.takes(in: pattern)
        if !layers.isEmpty || !takes.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if !takes.isEmpty { takesSection(takes) }
                HStack {
                    SmallHeading(text: "LAYERS")
                    Spacer(minLength: 8)
                    beatTools(takes: takes).disabled(locked)
                    DrumLayerActions.clearBeatMenu(session: session, pattern: pattern, bar: bar, layers: layers)
                        .disabled(locked)
                }
                ForEach(layers) { layer in
                    row(layer, among: layers.map(\.pad))
                        .transition(Luz.Transition.pop(reduceMotion))
                }
            }
            .padding(12)
            .modifier(StudioSurface())
            .animation(reduceMotion ? nil : Luz.Motion.snap, value: layers)
            .animation(reduceMotion ? nil : Luz.Motion.snap, value: takes)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("jam.layers")
        }
    }

    /// Stage 3: variations of the beat, an automatic fill at the end, comping takes.
    private func beatTools(takes: [DrumTakes.Summary]) -> some View {
        Menu {
            Button("Variations of this beat…", systemImage: "wand.and.stars") { session.toolPatternID = pattern?.id; session.sheet = .variations }
            Button("Beat machine…", systemImage: "square.grid.4x3.fill") { session.sheet = .beatMachine }
            Button("Starter grooves…", systemImage: "music.quarternote.3") { session.sheet = .grooves }
            Menu("Add a fill at the end", systemImage: "music.quarternote.3") {
                ForEach(FillGenerator.Kind.allCases, id: \.self) { kind in
                    Button(LocalizedStringKey(kind.title)) { DrumLayerActions.addFill(session: session, pattern: pattern, kind: kind) }
                }
            }
            if takes.count >= 2 {
                Button("Build the best take…", systemImage: "rectangle.stack.badge.play") { session.toolPatternID = pattern?.id; session.sheet = .comp }
            }
        } label: {
            Label("Beat tools", systemImage: "wand.and.stars").labelStyle(.iconOnly).font(.body.weight(.semibold))
                .foregroundStyle(Color.mint).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityIdentifier("jam.beat-tools")
    }

    /// Recorded takes stay separate from the programmed beat: delete or mute only the
    /// last idea you played, or keep it (merge it into the beat).
    @ViewBuilder private func takesSection(_ takes: [DrumTakes.Summary]) -> some View {
        HStack {
            SmallHeading(text: "TAKES")
            Spacer(minLength: 8)
            if let latest = takes.max(by: { $0.number < $1.number }) {
                Button(role: .destructive) { DrumLayerActions.deleteTake(session: session, pattern: pattern, take: latest.id) } label: {
                    Label("Delete last take", systemImage: "arrow.uturn.backward.circle").font(.caption.weight(.semibold))
                        .foregroundStyle(Color.record).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(StudioQuietButtonStyle(plate: false))
                .disabled(locked)
                .accessibilityIdentifier("jam.takes.delete-last")
            }
        }
        HStack(spacing: 6) {
            Image(systemName: "square.grid.3x3").font(.caption).foregroundStyle(Color.muted).frame(width: 14).accessibilityHidden(true)
            Text("Programmed").font(.subheadline.weight(.semibold))
            Spacer(minLength: 4)
            Text("\(DrumTakes.programmedHits(in: pattern)) hits").font(.caption2.monospacedDigit()).foregroundStyle(Color.muted)
        }
        .frame(minHeight: 36)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("jam.takes.programmed")
        ForEach(takes.sorted { $0.number > $1.number }) { take in
            HStack(spacing: 6) {
                Image(systemName: "record.circle").font(.caption).foregroundStyle(take.muted ? Color.muted : Color.record).frame(width: 14).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.title(take)).font(.subheadline.weight(.semibold))
                        .foregroundStyle(take.muted ? Color.muted : Color.studioText)
                        .strikethrough(take.muted, color: Color.muted)
                    Group {
                        if take.canRetime { Text("\(take.hits) hits") + Text(verbatim: " · ") + Text(LocalizedStringKey((take.timing ?? .natural).summary)) }
                        else { Text("\(take.hits) hits") }
                    }.font(.caption2.monospacedDigit()).foregroundStyle(Color.muted).accessibilityIdentifier("jam.take.summary.\(take.number)")
                }
                Spacer(minLength: 4)
                Button { DrumLayerActions.setTakeMuted(session: session, pattern: pattern, take: take.id, muted: !take.muted) } label: {
                    Image(systemName: take.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(take.muted ? Color.record : Color.drums)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(StudioQuietButtonStyle(plate: false))
                .accessibilityLabel(Text("Mute take \(take.number)"))
                .accessibilityValue(LocalizedStringKey(take.muted ? "On" : "Off"))
                .accessibilityIdentifier("jam.take.mute.\(take.number)")
                if take.canRetime { timingMenu(take) }
                Menu {
                    Button("Keep in the beat", systemImage: "checkmark.circle") { DrumLayerActions.keepTake(session: session, pattern: pattern, take: take.id) }
                    Button("Delete take", systemImage: "trash", role: .destructive) { DrumLayerActions.deleteTake(session: session, pattern: pattern, take: take.id) }
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Color.muted).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(Text("More for take \(take.number)"))
                .accessibilityIdentifier("jam.take.more.\(take.number)")
            }
            .disabled(locked)
            .frame(minHeight: 44)
            .transition(Luz.Transition.pop(reduceMotion))
        }
        Divider().padding(.vertical, 4)
    }

    /// 55: the take as played, or pulled to a grid with a strength — one Undo, nothing is lost.
    private func timingMenu(_ take: DrumTakes.Summary) -> some View {
        let current = take.timing ?? .natural
        return Menu {
            Section("Timing of this take") {
                ForEach(Quantize.menu, id: \.rawValue) { grid in
                    Button {
                        DrumLayerActions.retime(session: session, pattern: pattern, take: take.id,
                                                timing: TakeTiming(grid, strength: grid == .off ? 1 : (current.isNatural ? 1 : current.strength), swing: session.swing))
                    } label: {
                        if current.quantize == grid || (grid == .off && current.isNatural) { Label(LocalizedStringKey(grid.label), systemImage: "checkmark") } else { Text(LocalizedStringKey(grid.label)) }
                    }
                }
            }
            if !current.isNatural {
                Section("Strength") {
                    ForEach(TakeTiming.strengths, id: \.self) { strength in
                        Button {
                            var next = current; next.strength = strength
                            DrumLayerActions.retime(session: session, pattern: pattern, take: take.id, timing: next)
                        } label: {
                            if current.strength == strength { Label("\(Int(strength * 100))%", systemImage: "checkmark") } else { Text(verbatim: "\(Int(strength * 100))%") }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: current.isNatural ? "waveform.path" : "square.grid.3x1.below.line.grid.1x2").foregroundStyle(Color.drums)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Timing of take \(take.number)"))
        .accessibilityValue(LocalizedStringKey(current.summary))
        .accessibilityIdentifier("jam.take.timing.\(take.number)")
    }

    private func row(_ layer: DrumLayers.Layer, among pads: [Int]) -> some View {
        HStack(spacing: 6) {
            Circle().fill(Color.drums.opacity(layer.muted ? 0.25 : 1)).frame(width: 8, height: 8).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(LocalizedStringKey(Compiler.padNames[layer.pad])).font(.subheadline.weight(.semibold))
                    .foregroundStyle(layer.muted ? Color.muted : Color.studioText)
                    .strikethrough(layer.muted, color: Color.muted)
                Text("\(layer.hits) hits").font(.caption2.monospacedDigit()).foregroundStyle(Color.muted)
            }
            // U27: drag a pad onto another row to swap their hits and sounds (one Undo).
            .contentShape(Rectangle())
            .draggable(PadEditing.dragPayload(layer.pad)) {
                Label(LocalizedStringKey(Compiler.padNames[layer.pad]), systemImage: "square.grid.2x2.fill").padding(8).background(Color.panel, in: Capsule())
            }
            .accessibilityIdentifier("jam.layer.drag.\(layer.pad)")
            Spacer(minLength: 4)
            Button { DrumLayerActions.toggleMute(session: session, pad: layer.pad) } label: {
                Image(systemName: layer.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(layer.muted ? Color.record : Color.drums)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(StudioQuietButtonStyle(plate: false))
            .accessibilityLabel(Text("Mute \(Text(LocalizedStringKey(Compiler.padNames[layer.pad])))"))
            .accessibilityValue(LocalizedStringKey(layer.muted ? "On" : "Off"))
            .accessibilityIdentifier("jam.layer.mute.\(layer.pad)")
            Button { DrumLayerActions.solo(session: session, pad: layer.pad, among: pads) } label: {
                Text(verbatim: "S").font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.drums)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(StudioQuietButtonStyle(plate: false))
            .accessibilityLabel(Text("Solo \(Text(LocalizedStringKey(Compiler.padNames[layer.pad])))"))
            .accessibilityIdentifier("jam.layer.solo.\(layer.pad)")
            DrumLayerActions.layerMenu(session: session, pattern: pattern, pad: layer.pad, bar: bar, hits: layer.hits)
        }
        .disabled(locked)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            guard !locked, let from = items.compactMap(PadEditing.pad(fromDrag:)).first, from != layer.pad,
                  let track = session.project.tracks.first(where: { $0.role == .drums })?.id else { return false }
            let revision = session.project.revision
            session.edit { try PadEditing.swap(from, layer.pad, track: track, in: &$0) }
            if session.project.revision > revision { Luz.Haptics.success(); return true }
            return false
        }
    }
}

/// The same actions as a compact menu (landscape Jam header).
struct DrumLayersMenu: View {
    @Bindable var session: Session
    let pattern: Pattern?
    var body: some View {
        let track = session.project.tracks.first { $0.role == .drums }
        let layers = DrumLayers.layers(in: pattern, track: track)
        let takes = DrumTakes.takes(in: pattern)
        Menu {
            if let latest = DrumTakes.latest(in: pattern) {
                Button("Delete last take", systemImage: "arrow.uturn.backward.circle", role: .destructive) { DrumLayerActions.deleteTake(session: session, pattern: pattern, take: latest.id) }
                ForEach(takes.sorted { $0.number > $1.number }) { take in
                    Menu {
                        Button(take.muted ? "Unmute" : "Mute", systemImage: take.muted ? "speaker.wave.2" : "speaker.slash") { DrumLayerActions.setTakeMuted(session: session, pattern: pattern, take: take.id, muted: !take.muted) }
                        Button("Keep in the beat", systemImage: "checkmark.circle") { DrumLayerActions.keepTake(session: session, pattern: pattern, take: take.id) }
                        Button("Delete take", systemImage: "trash", role: .destructive) { DrumLayerActions.deleteTake(session: session, pattern: pattern, take: take.id) }
                    } label: { Label(DrumLayersView.title(take), systemImage: take.muted ? "speaker.slash" : "record.circle") }
                }
                Divider()
            }
            ForEach(layers) { layer in
                Menu {
                    // U30 menu: pad row — Listen · … · Clear (last, red).
                    Button("Hear the pad", systemImage: "speaker.wave.2") { if session.ensureAudio() { session.audio.pad(layer.pad) } }
                        .accessibilityIdentifier("jam.layer-row.\(layer.pad).listen")
                    Button(layer.muted ? "Unmute" : "Mute", systemImage: layer.muted ? "speaker.wave.2" : "speaker.slash") {
                        DrumLayerActions.toggleMute(session: session, pad: layer.pad)
                    }
                    Button("Solo", systemImage: "headphones") { DrumLayerActions.solo(session: session, pad: layer.pad, among: layers.map(\.pad)) }
                    Button("Clear layer", systemImage: "trash", role: .destructive) { DrumLayerActions.clear(session: session, pattern: pattern, pad: layer.pad, bar: nil) }
                    // U30 end
                } label: {
                    Label { Text("\(Text(LocalizedStringKey(Compiler.padNames[layer.pad]))) · \(layer.hits)") }
                        icon: { Image(systemName: layer.muted ? "speaker.slash" : "speaker.wave.2") }
                }
            }
            if !layers.isEmpty {
                Divider()
                Button("Clear whole beat", systemImage: "trash", role: .destructive) { DrumLayerActions.clearAll(session: session, pattern: pattern, bar: nil) }
            }
        } label: {
            Image(systemName: "square.3.layers.3d").foregroundStyle(Color.drums).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled((layers.isEmpty && takes.isEmpty) || session.performance.contextActive || session.recording || session.armed)
        .accessibilityLabel("Layers")
        .accessibilityIdentifier("jam.layers-menu")
    }
}

/// Every layer action is one undoable project edit.
@MainActor enum DrumLayerActions {
    static func toggleMute(session: Session, pad: Int) {
        guard let t = session.project.tracks.firstIndex(where: { $0.role == .drums }) else { return }
        let muted = !session.project.tracks[t].isPadMuted(pad)
        session.edit { p in DrumLayers.setMuted(&p.tracks[t], pad: pad, muted: muted) }
        Luz.Haptics.selection()
    }

    static func solo(session: Session, pad: Int, among pads: [Int]) {
        guard let t = session.project.tracks.firstIndex(where: { $0.role == .drums }) else { return }
        session.edit { p in DrumLayers.solo(&p.tracks[t], pad: pad, among: pads) }
        Luz.Haptics.selection()
    }

    static func clear(session: Session, pattern: Pattern?, pad: Int, bar: Int?) {
        guard let id = pattern?.id else { return }
        session.edit { p in
            guard let i = p.patterns.firstIndex(where: { $0.id == id }) else { return }
            DrumLayers.clear(&p.patterns[i], pad: pad, bar: bar)
        }
        Luz.Haptics.warning()
    }

    static func clearAll(session: Session, pattern: Pattern?, bar: Int?) {
        guard let id = pattern?.id else { return }
        session.edit { p in
            guard let i = p.patterns.firstIndex(where: { $0.id == id }) else { return }
            DrumLayers.clearAll(&p.patterns[i], bar: bar)
        }
        Luz.Haptics.warning()
    }

    private static func editPattern(_ session: Session, _ pattern: Pattern?, _ change: @escaping (inout Pattern) -> Void) {
        guard let id = pattern?.id else { return }
        session.edit { p in
            guard let i = p.patterns.firstIndex(where: { $0.id == id }) else { return }
            change(&p.patterns[i])
        }
    }
    /// I8 · A fill in the last two beats of the pattern, as its own take.
    static func addFill(session: Session, pattern: Pattern?, kind: FillGenerator.Kind) {
        guard let id = pattern?.id else { return }
        session.edit { p in
            guard let i = p.patterns.firstIndex(where: { $0.id == id }) else { return }
            guard FillGenerator.add(kind, beats: 2, endingAt: p.patterns[i].length, to: &p.patterns[i]) != nil else { throw MusicError.tooDense }
        }
        Luz.Haptics.success()
    }
    /// The deleted take goes to Recently deleted (U8), so it can come back after a relaunch.
    static func deleteTake(session: Session, pattern: Pattern?, take: UUID) {
        guard let id = pattern?.id else { return }
        session.edit { try ProjectTrash.deleteTake(take, pattern: id, in: &$0) }
        Luz.Haptics.warning()
    }
    static func setTakeMuted(session: Session, pattern: Pattern?, take: UUID, muted: Bool) {
        editPattern(session, pattern) { DrumTakes.setMuted(&$0, take: take, muted: muted) }
        Luz.Haptics.selection()
    }
    /// 55: move a take between its natural feel and a grid (one Undo).
    static func retime(session: Session, pattern: Pattern?, take: UUID, timing: TakeTiming) {
        guard let id = pattern?.id else { return }
        session.edit { project in
            guard let index = project.patterns.firstIndex(where: { $0.id == id }) else { throw MusicError.invalidProject }
            try DrumTakeTiming.apply(timing, take: take, in: &project.patterns[index])
        }
        Luz.Haptics.selection()
    }
    static func keepTake(session: Session, pattern: Pattern?, take: UUID) {
        editPattern(session, pattern) { DrumTakes.keep(&$0, take: take) }
        Luz.Haptics.success()
    }

    /// The trailing ⋯ of a layer row: clearing is a menu step, never a single stray tap.
    static func euclid(session: Session, pattern: Pattern?, pad: Int, bar: Int, hits: Int) {
        guard let id = pattern?.id else { return }
        session.edit { p in
            guard let i = p.patterns.firstIndex(where: { $0.id == id }) else { return }
            Euclid.apply(hits: hits, pad: pad, bar: min(bar, p.patterns[i].length / barTicks - 1), to: &p.patterns[i])
        }
        Luz.Haptics.success()
    }
    static func layerMenu(session: Session, pattern: Pattern?, pad: Int, bar: Int?, hits: Int) -> some View {
        Menu {
            // U30 menu: pad — Listen · … · Clear (last, red).
            Button("Hear the pad", systemImage: "speaker.wave.2") { if session.ensureAudio() { session.audio.pad(pad) } }
                .accessibilityIdentifier("jam.layer.\(pad).listen")
            if let bar {
                Button("Clear in bar \(bar + 1)", systemImage: "eraser") { clear(session: session, pattern: pattern, pad: pad, bar: bar) }
            }
            // I26: an even spread of N hits over the bar's 16 steps.
            Menu("Euclidean rhythm", systemImage: "circle.hexagongrid") {
                ForEach([3, 4, 5, 7, 9, 11], id: \.self) { count in
                    Button("\(count) of 16") { euclid(session: session, pattern: pattern, pad: pad, bar: bar ?? 0, hits: count) }
                }
            }
            // U27: trade this pad's hits and sound with another pad.
            Menu("Swap with pad", systemImage: "arrow.left.arrow.right") {
                ForEach((0..<16).filter { $0 != pad }, id: \.self) { other in
                    Button(LocalizedStringKey(Compiler.padNames[other])) {
                        guard let track = session.project.tracks.first(where: { $0.role == .drums })?.id else { return }
                        session.edit { try PadEditing.swap(pad, other, track: track, in: &$0) }
                    }
                }
            }
            Button("Clear layer", systemImage: "trash", role: .destructive) { clear(session: session, pattern: pattern, pad: pad, bar: nil) }
                .disabled(hits == 0)
            // U30 end
        } label: {
            Image(systemName: "ellipsis").foregroundStyle(Color.muted).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(Text("More for \(Text(LocalizedStringKey(Compiler.padNames[pad])))"))
        .accessibilityIdentifier("jam.layer.more.\(pad)")
    }

    static func clearBeatMenu(session: Session, pattern: Pattern?, bar: Int?, layers: [DrumLayers.Layer]) -> some View {
        Menu {
            if let bar {
                Button("Clear bar \(bar + 1)", systemImage: "eraser") { clearAll(session: session, pattern: pattern, bar: bar) }
            }
            Button("Clear whole beat", systemImage: "trash", role: .destructive) { clearAll(session: session, pattern: pattern, bar: nil) }
            if layers.contains(where: \.muted) {
                Button("Unmute all", systemImage: "speaker.wave.2") {
                    guard let t = session.project.tracks.firstIndex(where: { $0.role == .drums }) else { return }
                    session.edit { p in p.tracks[t].mutedPads = nil }
                }
            }
        } label: {
            Label("Clear", systemImage: "trash").font(.caption.weight(.semibold)).foregroundStyle(Color.record)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityIdentifier("jam.layers.clear")
    }
}
