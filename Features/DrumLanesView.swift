import SwiftUI
import MusicDomain

/// Pocket beat lanes: kick, snare and hats (plus any other pad used in the bar)
/// as rows of sixteen steps, so a rhythm is written without switching pads.
/// Tapping a lane's name selects that pad for the velocity controls.
struct DrumLanesView: View {
    let pattern: Pattern?
    let bar: Int
    @Binding var selectedPad: Int
    let audio: AudioController
    let origin: Int
    /// Layers silenced in the Layers panel: shown dimmed with a crossed speaker.
    var mutedPads: Set<Int> = []
    let toggle: (_ pad: Int, _ tick: Int) -> Void
    /// I25 · I27: chance and ratchet of a lit step (touch and hold the step).
    var adjust: ((_ pad: Int, _ tick: Int, _ change: StepAdjust) -> Void)? = nil
    /// 66 · J: what a tap edits. In a value mode a tap (or a VoiceOver action) writes through `edit`
    /// and lights an unlit step; On/Off toggles through `toggle` as before.
    var mode: StepEditMode = .onOff
    var edit: ((_ pad: Int, _ tick: Int, _ change: StepEditing.Change) -> Void)? = nil
    /// The velocity of a step lit from a value mode (the Velocity slider under the steps).
    var defaultVelocity = 100
    /// I24: straight or triplet steps.
    var division: StepDivision = .sixteenth
    /// 59: a recorded kit's pad names ("Cajón · bass") and the pads that keep their own sample.
    var padLabels: [Int: String] = [:]
    var ownPads: Set<Int> = []
    enum StepAdjust { case chance(Int?), ratchet(Int?) }

    static let corePads = [0, 1, 2, 3]
    private static let labelWidth: CGFloat = 58

    /// Core lanes first, then every other pad that has a hit in this bar.
    static func lanes(for pattern: Pattern?, bar: Int, selected: Int) -> [Int] {
        let used = Set((pattern?.drums ?? []).filter { $0.tick / barTicks == bar }.map(\.pad))
        let extra = used.union([selected]).subtracting(corePads).filter { (0..<16).contains($0) }.sorted()
        return corePads + extra
    }

    var body: some View {
        let lanes = Self.lanes(for: pattern, bar: bar, selected: selectedPad)
        // One hit per pad and step: the loudest, as the lanes have always drawn it.
        let hits = Dictionary((pattern?.drums ?? []).filter { $0.tick / barTicks == bar }.map { ("\($0.pad).\($0.tick)", $0) },
                              uniquingKeysWith: { a, b in a.velocity >= b.velocity ? a : b })
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                Color.clear.frame(width: Self.labelWidth, height: 1)
                LaneTicker(audio: audio, bar: bar, origin: origin, length: pattern?.length ?? barTicks, division: division)
            }
            ForEach(lanes, id: \.self) { pad in
                row(pad, hits: hits)
            }
        }
        // 66 · J: the lanes are a dense editor; past AX2 the lane names show in the large content viewer.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("jam.lanes")
    }

    private func row(_ pad: Int, hits: [String: DrumEvent]) -> some View {
        let selected = pad == selectedPad
        let muted = mutedPads.contains(pad)
        return HStack(spacing: 0) {
            Button { selectedPad = pad; Luz.Haptics.selection() } label: {
                HStack(spacing: 2) {
                    if muted { Image(systemName: "speaker.slash.fill").font(.caption2).foregroundStyle(Color.record).accessibilityLabel("Muted") }
                    Text(verbatim: KitPads.name(pad, labels: padLabels))
                }
                    .font(.caption.weight(selected ? .bold : .medium))
                    .foregroundStyle(selected ? Color.drums : Color.muted)
                    .lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.leading)
                    .frame(width: Self.labelWidth - 4, height: 46, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityShowsLargeContentViewer { Text(verbatim: KitPads.name(pad, labels: padLabels)) }
                .accessibilityIdentifier("jam.lane.\(pad)")
                // 59: a pad that keeps the musician's own sample over the recorded kit (outside the
                // button, so it is its own element).
                .overlay(alignment: .bottomLeading) {
                    if ownPads.contains(pad) {
                        Text("own").font(.caption2).foregroundStyle(Color.muted).allowsHitTesting(false)
                            .accessibilityIdentifier("drum.lane.\(pad).own")
                    }
                }
            Spacer(minLength: 4).frame(maxWidth: 4)
            HStack(spacing: division.steps > 16 ? 1 : 2) {
                ForEach(0..<division.steps, id: \.self) { step in
                    let tick = division.tick(bar: bar, step: step)
                    cell(pad: pad, step: step, tick: tick, hit: hits["\(pad).\(tick)"], selected: selected)
                        .padding(.leading, step > 0 && step % division.perBeat == 0 ? (division.steps > 16 ? 3 : 4) : 0)
                }
            }
            .opacity(muted ? 0.4 : 1)
        }
    }

    private func cell(pad: Int, step: Int, tick: Int, hit: DrumEvent?, selected: Bool) -> some View {
        let on = hit != nil
        let level = Double(hit?.velocity ?? 0) / 127
        let value = StepEditing.shortValue(hit, mode: mode)
        return Button { tap(pad: pad, tick: tick, hit: hit); Luz.Haptics.selection() } label: {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(on ? Color.drums.opacity(0.45 + 0.55 * level) : Color.raised.opacity(step % division.perBeat == 0 ? 1 : 0.6))
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(selected && !on ? Color.drums.opacity(0.35) : .clear, lineWidth: 1)
                }
                .frame(maxWidth: .infinity).frame(height: 46)
                // 66 · J: a lit step carries a bar as tall as its velocity, so on, off and loudness never rest on colour alone.
                .overlay(alignment: .bottom) {
                    if let hit {
                        Capsule().fill(Color.ink.opacity(0.75)).frame(width: 3, height: max(4, 30 * CGFloat(hit.velocity) / 127)).padding(.bottom, 4)
                    }
                }
                .overlay {
                    // A chance step is outlined with dashes; a ratchet shows ×N; a value mode shows the value.
                    if hit?.probability != nil { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.ink.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])) }
                    if let value { Text(verbatim: value).font(.system(size: 11, weight: .bold)).foregroundStyle(Color.ink).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 1) }
                    else if let times = hit?.ratchet { Text(verbatim: "×\(times)").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.ink) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(StudioQuietButtonStyle(plate: false))
        .contextMenu {
            if on, let adjust {
                Menu("Chance") {
                    ForEach([100, 75, 50, 25], id: \.self) { percent in
                        Button("\(percent)%") { adjust(pad, tick, .chance(percent == 100 ? nil : percent)) }
                    }
                }
                Menu("Ratchet") {
                    ForEach([1, 2, 3, 4], id: \.self) { times in
                        Button(times == 1 ? "Once" : "×\(times)") { adjust(pad, tick, .ratchet(times == 1 ? nil : times)) }
                    }
                }
            }
        }
        .accessibilityLabel(Text("\(Text(verbatim: KitPads.name(pad, labels: padLabels))), step \(step + 1)"))
        .accessibilityValue(mode == .onOff ? Text(LocalizedStringKey(on ? "On" : "Off")) : Text(verbatim: StepEditing.spokenValue(hit, mode: mode)))
        .modifier(StepValueActions(mode: mode, hit: hit, defaultVelocity: defaultVelocity) { change in edit?(pad, tick, change) })
        .accessibilityIdentifier(selected ? "jam.step.\(step)" : "jam.lane.\(pad).\(step)")
    }

    /// On/Off toggles; a value mode lights the step or moves its value to the next preset.
    private func tap(pad: Int, tick: Int, hit: DrumEvent?) {
        if mode == .onOff || edit == nil { toggle(pad, tick) }
        else { edit?(pad, tick, StepEditing.tapped(hit, mode: mode, defaultVelocity: defaultVelocity)) }
    }
}

/// 66 · J: VoiceOver actions for a step in a value mode ("Louder", "More likely", "More repeats" and back).
/// Actions, not an adjustable trait: the step stays a button for every other assistive technology.
struct StepValueActions: ViewModifier {
    let mode: StepEditMode
    let hit: DrumEvent?
    let defaultVelocity: Int
    let edit: (StepEditing.Change) -> Void

    private var names: (up: String, down: String)? {
        switch mode {
        case .onOff: nil
        case .velocity: (up: AccessCopy.text("Louder"), down: AccessCopy.text("Softer"))
        case .chance: (up: AccessCopy.text("More likely"), down: AccessCopy.text("Less likely"))
        case .repeats: (up: AccessCopy.text("More repeats"), down: AccessCopy.text("Fewer repeats"))
        }
    }

    func body(content: Content) -> some View {
        content.accessibilityActions {
            if let names {
                Button(names.up) { apply(1) }
                if hit != nil { Button(names.down) { apply(-1) } }
            }
        }
    }

    private func apply(_ direction: Int) {
        guard let change = StepEditing.adjusted(hit, mode: mode, by: direction, defaultVelocity: defaultVelocity) else { return }
        edit(change)
        Luz.Haptics.selection()
    }
}

/// The only view of the lanes that reads the transport tick.
private struct LaneTicker: View {
    let audio: AudioController
    let bar: Int
    let origin: Int
    let length: Int
    var division: StepDivision = .sixteenth

    var body: some View {
        let position = length > 0 ? ((Int(audio.tick) - origin) % length + length) % length : -1
        let current = audio.playing && position / barTicks == bar ? (position % barTicks) / division.ticks : -1
        HStack(spacing: division.steps > 16 ? 1 : 2) {
            ForEach(0..<division.steps, id: \.self) { step in
                Capsule().fill(step == current ? Color.mint : Color.muted.opacity(step % division.perBeat == 0 ? 0.55 : 0.2))
                    .frame(maxWidth: .infinity).frame(height: 3)
                    .padding(.leading, step > 0 && step % division.perBeat == 0 ? (division.steps > 16 ? 3 : 4) : 0)
            }
        }
        .transaction { $0.animation = nil }
        .accessibilityHidden(true)
    }
}

/// 59 · A recorded kit's pad names and own pads for the drum lanes and beat steps
/// (BUILD59_DESIGN §2.3–2.4): percussion kits say "Cajón · bass" instead of "Kick".
enum KitPads {
    /// The drum track's recorded kit, if it plays one.
    static func kit(of track: Track?) -> InstrumentEntry? {
        InstrumentCatalog.entry(track?.studioSound).flatMap { entry in entry.isKit ? entry : nil }
    }

    static func labels(for track: Track?) -> [Int: String] { labels(of: kit(of: track)) }

    static func labels(of kit: InstrumentEntry?) -> [Int: String] {
        guard let kit else { return [:] }
        var result: [Int: String] = [:]
        for pad in 0..<16 { if let name = InstrumentNames.pad(pad, of: kit) { result[pad] = name } }
        return result
    }

    static func own(for track: Track?) -> Set<Int> { kit(of: track) == nil ? [] : Set(track?.studioKitOwnPads ?? []) }

    /// The kit's name for `pad`, else the classic localized pad name.
    static func name(_ pad: Int, labels: [Int: String]) -> String {
        labels[pad] ?? NSLocalizedString(Compiler.padNames[pad], comment: "Pad")
    }
}
