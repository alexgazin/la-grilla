import SwiftUI
import MusicDomain

// MARK: - 72 · «Лента»: the panels added in build 72
//
// Tapes of different lengths, timing (sync, count-in, click, latency), the head's character, feed, nudge and walk,
// the slow journey and the generator, Claude as the sound designer, sources from the song, pedals and keys,
// the stage screen, and the recorded performance with its video.

/// Loop length in words: "free length", "4 bars", "5 beats".
enum TapeLength {
    static func text(_ settings: TapeSettings) -> String {
        if settings.beats > 0 { return TapeCopy.format("%d beats", settings.beats) }
        return settings.bars == 0 ? TapeCopy.text("free length") : TapeCopy.format("%d bars", settings.bars)
    }
}

/// "4:07" for a duration in seconds.
enum TapeTime {
    static func text(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Names of the keys that Bluetooth page turners and keyboards send, as the pedal map stores them.
enum TapeKeys {
    /// A pedal or key as the user reads it ("Пробел", "MIDI CC 64").
    static func title(_ input: TapePedalInput) -> String {
        if case .key("space") = input.normalized { return TapeCopy.text("Space bar") }
        if case .key = input { return TapeCopy.text(input.title) }
        return input.title
    }

    static func name(_ press: KeyPress) -> String? {
        switch press.key {
        case .space: return "space"
        case .return: return "return"
        case .pageDown: return "pageDown"
        case .pageUp: return "pageUp"
        case .leftArrow: return "leftArrow"
        case .rightArrow: return "rightArrow"
        case .upArrow: return "upArrow"
        case .downArrow: return "downArrow"
        case .escape: return nil
        default:
            let characters = press.characters.lowercased()
            guard characters.count == 1, let scalar = characters.unicodeScalars.first,
                  CharacterSet.alphanumerics.contains(scalar) else { return nil }
            return characters
        }
    }
}

/// A rounded dark card with a section title, used by every panel here.
private struct TapeCard<Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: title.uppercased()).font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(TapePalette.dim)
                Spacer()
                if let detail { Text(verbatim: detail).font(.caption).foregroundStyle(TapePalette.tape) }
            }
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(TapePalette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}

/// A switch with a second line that says what it does.
private struct TapeToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    var tint = TapePalette.tape
    var id: String?

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).foregroundStyle(TapePalette.ink)
                Text(verbatim: detail).font(.caption).foregroundStyle(TapePalette.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(tint)
        .accessibilityIdentifier(id ?? "")
    }
}

/// A row of capsules to pick one value from a few.
private struct TapeChoice<Value: Hashable>: View {
    let title: String
    let values: [Value]
    @Binding var selection: Value
    var color = TapePalette.tape
    let label: (Value) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title).font(.subheadline).foregroundStyle(TapePalette.ink)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(values, id: \.self) { value in
                        let selected = value == selection
                        Button { selection = value; Luz.Haptics.selection() } label: {
                            Text(verbatim: label(value))
                                .font(.footnote.weight(selected ? .bold : .regular))
                                .padding(.horizontal, 14).frame(minWidth: 44, minHeight: 44)
                                .background(Capsule().fill(selected ? color.opacity(0.3) : TapePalette.well))
                                .overlay(Capsule().stroke(selected ? color : .clear, lineWidth: 1))
                                .foregroundStyle(selected ? TapePalette.ink : TapePalette.dim)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// A slider row with the value written next to the title.
private struct TapeLine: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var color = TapePalette.tape
    let text: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(verbatim: title).font(.subheadline).foregroundStyle(TapePalette.ink)
                Spacer()
                Text(verbatim: text(value)).font(.subheadline.monospacedDigit()).foregroundStyle(color)
            }
            Slider(value: $value, in: range).tint(color).accessibilityLabel(title).accessibilityValue(text(value))
        }
    }
}

private func percent(_ value: Double) -> String { String(format: "%.0f%%", value * 100) }

// MARK: Tapes

/// Up to three tapes of different lengths that play together (3 against 4 against 5).
struct TapeDeckStrip: View {
    @Bindable var model: TapeLooperModel

    var body: some View {
        if model.deck.tapes.count > 1 || model.hasLoop {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: TapeCopy.text("Tapes").uppercased()).font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(TapePalette.dim)
                    Spacer()
                    if model.deck.tapes.count > 1, let cycle = model.deck.cycleBeats {
                        Text(verbatim: TapeCopy.format("they meet again every %d beats", cycle)).font(.caption).foregroundStyle(TapePalette.tape)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(model.deck.tapes.indices, id: \.self) { index in tapeCell(index) }
                    if model.deck.tapes.count < TapeDeck.maximumTapes {
                        Button(action: model.addTape) {
                            VStack(spacing: 4) {
                                Image(systemName: "plus").font(.headline)
                                Text(verbatim: TapeCopy.text("Add a tape")).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity, minHeight: 76)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(TapePalette.tape.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                            .foregroundStyle(TapePalette.tape)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("tape.add-tape")
                    }
                }
                if model.deck.tapes.count > 1 {
                    TapeLine(title: TapeCopy.format("Tape %d level", model.deck.selected + 1),
                             value: Binding(get: { model.deck.levels[model.deck.selected] }, set: { model.deck.levels[model.deck.selected] = $0 }),
                             range: 0...1, text: percent)
                        .padding(12)
                        .background(TapePalette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private func tapeCell(_ index: Int) -> some View {
        let selected = model.deck.selected == index
        let muted = model.deck.muted[index]
        let tape = model.deck.tapes[index]
        let mode = index < model.modes.count ? model.modes[index] : .empty
        return Button { model.selectTape(index) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Circle().fill(dot(mode, muted: muted)).frame(width: 8, height: 8)
                    Text(verbatim: TapeCopy.format("Tape %d", index + 1)).font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                    if muted { Image(systemName: "speaker.slash.fill").font(.caption2) }
                }
                Text(verbatim: TapeLength.text(tape)).font(.caption2).foregroundStyle(TapePalette.dim).lineLimit(1)
                Text(verbatim: percent(model.deck.levels[index])).font(.caption.monospacedDigit()).foregroundStyle(TapePalette.dim)
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selected ? TapePalette.tape.opacity(0.18) : TapePalette.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(selected ? TapePalette.tape : .clear, lineWidth: 1.2))
            .foregroundStyle(selected ? TapePalette.ink : TapePalette.dim)
            .opacity(muted ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(muted ? TapeCopy.text("Unmute") : TapeCopy.text("Mute"), systemImage: muted ? "speaker.wave.2" : "speaker.slash") { model.toggleMute(index) }
            if model.deck.tapes.count > 1 {
                Button(TapeCopy.text("Remove the tape"), systemImage: "trash", role: .destructive) { model.removeTape(index) }
            }
        }
        .accessibilityLabel(TapeCopy.format("Tape %d", index + 1))
        .accessibilityValue(TapeLength.text(tape) + (muted ? ", " + TapeCopy.text("muted") : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("tape.tape.\(index)")
    }

    private func dot(_ mode: TapeLooper.Mode, muted: Bool) -> Color {
        switch mode {
        case .recording, .overdubbing: TapePalette.record
        case .playing: muted ? TapePalette.dim : TapePalette.heads[2]
        case .armed, .counting: TapePalette.heads[1]
        default: TapePalette.dim.opacity(0.4)
        }
    }
}

/// When the song's tempo changed since the tapes were stored.
struct TapeTempoCard: View {
    @Bindable var model: TapeLooperModel
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "metronome").foregroundStyle(TapePalette.heads[1])
            Text(verbatim: TapeCopy.format("The song is now at %d BPM. Stretch the tapes to it?", Int(model.bpm.rounded())))
                .font(.footnote).foregroundStyle(TapePalette.ink)
            Spacer(minLength: 4)
            Button(TapeCopy.text("Stretch")) { model.fitToTempo() }
                .buttonStyle(.glassProminent).tint(TapePalette.heads[1].opacity(0.8))
                .accessibilityIdentifier("tape.fit-tempo")
        }
        .padding(12)
        .background(TapePalette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: A head's character

/// Character, feed into the tape, nudge and walk for one head.
struct TapeHeadExtras: View {
    @Bindable var model: TapeLooperModel
    let index: Int
    let color: Color

    var body: some View {
        let head = model.settings.heads[index]
        VStack(alignment: .leading, spacing: 12) {
            Divider().overlay(Color.white.opacity(0.08))
            TapeChoice(title: TapeCopy.text("Character"), values: TapeCharacter.allCases, selection: model.binding(\.character, head: index), color: color) {
                TapeCopy.text($0.title)
            }
            .accessibilityIdentifier("tape.character")
            if head.character != .clean {
                TapeLine(title: TapeCopy.text(amountTitle(head.character)), value: model.binding(\.amount, head: index), range: 0...1, color: color, text: percent)
            }
            TapeLine(title: TapeCopy.text("Back onto the tape"), value: model.binding(\.feed, head: index), range: 0...0.9, color: color) {
                $0 < 0.01 ? TapeCopy.text("off") : percent($0)
            }
            Text(verbatim: TapeCopy.text("The head records what it plays back onto the tape, like a tape echo: it repeats and changes every pass."))
                .font(.caption).foregroundStyle(TapePalette.dim).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                stepper(TapeCopy.text("Late by"), value: model.binding(\.nudge, head: index), range: 0...15) {
                    $0 == 0 ? TapeCopy.text("on time") : TapeCopy.format("%d/16", $0)
                }
                stepper(TapeCopy.text("Walks"), value: model.binding(\.walk, head: index), range: 0...16) {
                    $0 == 0 ? TapeCopy.text("stays") : TapeCopy.format("1/16 every %d passes", $0)
                }
            }
            if head.walk > 0 {
                Text(verbatim: TapeCopy.text("Step phasing: the head moves one sixteenth later every few passes and comes back in step after a full turn."))
                    .font(.caption).foregroundStyle(TapePalette.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func amountTitle(_ character: TapeCharacter) -> String {
        switch character {
        case .warm: "Saturation"
        case .crush: "Crush"
        case .grains: "Grain size"
        case .clean: "Amount"
        }
    }

    private func stepper(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, text: @escaping (Int) -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(.caption).foregroundStyle(TapePalette.dim)
            Stepper(value: value, in: range) {
                Text(verbatim: text(value.wrappedValue)).font(.subheadline.monospacedDigit()).foregroundStyle(color)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .accessibilityLabel(title)
            .accessibilityValue(text(value.wrappedValue))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: Timing

/// Sync with the song, count-in, click, where a free loop closes, latency, stereo input, the song underneath.
struct TapeTimingPanel: View {
    @Bindable var model: TapeLooperModel
    private let beatChoices = [0, 3, 5, 6, 7, 9, 10, 11, 12, 13, 15]

    var body: some View {
        TapeCard(title: TapeCopy.text("Timing"), detail: TapeCopy.format("%d BPM", Int(model.bpm.rounded()))) {
            TapeChoice(title: TapeCopy.text("Odd length in beats"), values: beatChoices, selection: model.global(\.beats)) {
                $0 == 0 ? TapeCopy.text("bars") : "\($0)"
            }
            .disabled(model.hasLoop)
            TapeToggle(title: TapeCopy.text("Start on the bar"), detail: TapeCopy.text("Recording waits for the next bar of the tape or the song, so loops always stay in step."),
                       isOn: model.global(\.sync), id: "tape.sync")
            TapeChoice(title: TapeCopy.text("Count-in"), values: [0, 1, 2], selection: model.global(\.countIn), color: TapePalette.heads[1]) {
                $0 == 0 ? TapeCopy.text("none") : TapeCopy.format("%d bars", $0)
            }
            TapeLine(title: TapeCopy.text("Click"), value: model.global(\.click), range: 0...1, color: TapePalette.heads[1]) {
                $0 < 0.01 ? TapeCopy.text("off") : percent($0)
            }
            if model.settings.click > 0.01 {
                TapeToggle(title: TapeCopy.text("Click all the time"), detail: TapeCopy.text("Otherwise it clicks only while counting in and recording."),
                           isOn: $model.clickAlways, tint: TapePalette.heads[1])
            }
            TapeChoice(title: TapeCopy.text("A free loop closes"), values: TapeClose.allCases, selection: model.global(\.closeOn)) { TapeCopy.text($0.title) }
            TapeToggle(title: TapeCopy.text("One pass per layer"), detail: TapeCopy.text("A layer stops by itself after one turn of the tape: hands stay on the instrument."),
                       isOn: model.global(\.onePass))
            HStack(spacing: 16) {
                knobLine(TapeCopy.text("Fading"), value: model.global(\.decay), color: TapePalette.heads[0])
                knobLine(TapeCopy.text("Shimmer"), value: model.global(\.shimmer), color: TapePalette.heads[3])
            }
            Text(verbatim: TapeCopy.text("Fading: old layers grow quieter every pass, as on two reels (Fripp & Eno). Shimmer: the space sings an octave above."))
                .font(.caption).foregroundStyle(TapePalette.dim).fixedSize(horizontal: false, vertical: true)
            TapeToggle(title: TapeCopy.text("Keep in the song's key"), detail: TapeCopy.text("Head intervals and «surprise me» use only notes that sound right in the song's key."),
                       isOn: $model.snapToKey)
            Divider().overlay(Color.white.opacity(0.08))
            TapeToggle(title: TapeCopy.text("Stereo input"), detail: TapeCopy.text("For an audio interface with two inputs: the tape keeps left and right."),
                       isOn: $model.stereoInput)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: TapeCopy.text("Latency")).foregroundStyle(TapePalette.ink)
                    Text(verbatim: latencyText).font(.caption.monospacedDigit()).foregroundStyle(TapePalette.dim)
                }
                Spacer()
                if model.latencyMilliseconds != nil {
                    Button(TapeCopy.text("Reset")) { model.latencyMilliseconds = nil }.buttonStyle(.glass)
                }
                Button { Task { await model.calibrate() } } label: {
                    if model.calibrating { ProgressView() } else { Text(verbatim: TapeCopy.text("Measure")) }
                }
                .buttonStyle(.glassProminent).tint(TapePalette.heads[2].opacity(0.8))
                .disabled(model.calibrating)
                .accessibilityIdentifier("tape.calibrate")
            }
            Text(verbatim: TapeCopy.text("The iPhone plays eight clicks and listens to them. Take the headphones off for the test."))
                .font(.caption).foregroundStyle(TapePalette.dim).fixedSize(horizontal: false, vertical: true)
            Divider().overlay(Color.white.opacity(0.08))
            Toggle(isOn: Binding(get: { model.backing }, set: { on in Task { await model.setBacking(on) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: TapeCopy.text("The song underneath")).foregroundStyle(TapePalette.ink)
                    Text(verbatim: TapeCopy.text("The selected part of the song plays with the tape, in time, and the tape follows its bars.")).font(.caption).foregroundStyle(TapePalette.dim)
                }
            }
            .tint(TapePalette.heads[2])
            .disabled(model.backingWorking)
            .accessibilityIdentifier("tape.backing")
            if model.backingWorking { ProgressView().tint(TapePalette.heads[2]) }
            if model.backing {
                TapeLine(title: TapeCopy.text("Song level"), value: $model.backingLevel, range: 0...1, color: TapePalette.heads[2], text: percent)
            }
        }
    }

    private var latencyText: String {
        if let ms = model.latencyMilliseconds { return TapeCopy.format("measured: %d ms", Int(ms.rounded())) }
        return TapeCopy.format("as the iPhone reports: %d ms", Int(model.reportedMilliseconds.rounded()))
    }

    private func knobLine(_ title: String, value: Binding<Double>, color: Color) -> some View {
        TapeLine(title: title, value: value, range: 0...1, color: color, text: percent).frame(maxWidth: .infinity)
    }
}

// MARK: Slow changes

/// The journey from scene A to B over minutes, and the generator that keeps changing the tape by itself.
struct TapeAutoPanel: View {
    @Bindable var model: TapeLooperModel
    private let minuteChoices: [Double] = [1, 3, 5, 10, 20]

    var body: some View {
        TapeCard(title: TapeCopy.text("Slow changes")) {
            HStack(spacing: 10) {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").font(.title3).foregroundStyle(TapePalette.heads[3])
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: TapeCopy.text("Journey A → B")).font(.headline).foregroundStyle(TapePalette.ink)
                    Text(verbatim: TapeCopy.text("The tape moves from scene A to scene B by itself, over minutes.")).font(.caption).foregroundStyle(TapePalette.dim)
                }
            }
            TapeChoice(title: TapeCopy.text("How long"), values: minuteChoices, selection: $model.journey.minutes, color: TapePalette.heads[3]) {
                TapeCopy.format("%d min", Int($0))
            }
            TapeChoice(title: TapeCopy.text("Path"), values: TapeJourney.Shape.allCases, selection: $model.journey.shape, color: TapePalette.heads[3]) { TapeCopy.text($0.title) }
            if model.journeyRunning {
                ProgressView(value: model.journeyProgress).tint(TapePalette.heads[3])
            }
            Button {
                model.journeyRunning ? model.stopJourney() : model.startJourney()
            } label: {
                Label { Text(verbatim: TapeCopy.text(model.journeyRunning ? "Stop the journey" : "Start the journey")) } icon: {
                    Image(systemName: model.journeyRunning ? "stop.fill" : "play.fill")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent).tint(TapePalette.heads[3].opacity(0.8))
            .accessibilityIdentifier("tape.journey")
            Divider().overlay(Color.white.opacity(0.08))
            HStack(spacing: 10) {
                Image(systemName: "infinity.circle").font(.title3).foregroundStyle(TapePalette.heads[2])
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: TapeCopy.text("Plays by itself")).font(.headline).foregroundStyle(TapePalette.ink)
                    Text(verbatim: TapeCopy.text("Every few seconds the tape changes a little: a head, a window, the space. For an installation or to listen.")).font(.caption).foregroundStyle(TapePalette.dim)
                }
            }
            TapeChoice(title: TapeCopy.text("How long"), values: minuteChoices, selection: $model.generator.minutes, color: TapePalette.heads[2]) {
                TapeCopy.format("%d min", Int($0))
            }
            TapeLine(title: TapeCopy.text("How much it changes"), value: $model.generator.amount, range: 0.1...1, color: TapePalette.heads[2], text: percent)
            TapeLine(title: TapeCopy.text("Every"), value: $model.generator.everySeconds, range: 4...60, color: TapePalette.heads[2]) { String(format: "%.0f s", $0) }
            Button {
                model.generatorRunning ? model.stopGenerator() : model.startGenerator()
            } label: {
                Label {
                    Text(verbatim: model.generatorRunning ? TapeCopy.format("Stop (%@ left)", TapeTime.text(model.generatorRemaining)) : TapeCopy.text("Let it play"))
                } icon: { Image(systemName: model.generatorRunning ? "stop.fill" : "sparkles") }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent).tint(TapePalette.heads[2].opacity(0.8))
            .disabled(!model.anyLoop)
            .accessibilityIdentifier("tape.generator")
        }
    }
}

// MARK: Claude

/// Ask in words: "darker", "like Basinski", "more space".
struct TapeClaudePanel: View {
    @Bindable var model: TapeLooperModel
    @FocusState private var typing: Bool
    private let quick = ["Darker", "Brighter", "More space", "Like Basinski", "Like Reich", "Like a music box", "Calmer", "Wilder"]

    var body: some View {
        TapeCard(title: TapeCopy.text("Ask Claude"), detail: model.claudeSource) {
            HStack(spacing: 8) {
                TextField(TapeCopy.text("What should the tape sound like?"), text: $model.claudeRequest)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(TapePalette.well, in: Capsule())
                    .foregroundStyle(TapePalette.ink)
                    .focused($typing)
                    .submitLabel(.send)
                    .onSubmit { Task { await model.askClaude() } }
                    .accessibilityIdentifier("tape.claude.field")
                Button { typing = false; Task { await model.askClaude() } } label: {
                    if model.claudeWorking { ProgressView().frame(width: 40, height: 40) }
                    else { Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)) }
                }
                .buttonStyle(.plain).foregroundStyle(TapePalette.heads[3])
                .disabled(model.claudeWorking || model.claudeRequest.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel(TapeCopy.text("Ask"))
            }
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(quick, id: \.self) { phrase in
                        Button { Task { await model.askClaude(TapeCopy.text(phrase)) } } label: {
                            Text(verbatim: TapeCopy.text(phrase)).font(.footnote)
                                .padding(.horizontal, 14).frame(minHeight: 44)
                                .background(Capsule().fill(TapePalette.well))
                                .foregroundStyle(TapePalette.dim)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(model.claudeWorking)
                    }
                }
            }
            .scrollIndicators(.hidden)
            if model.needsConsent {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: TapeCopy.text("Claude gets the tape's settings, the song's tempo and key and your words. No audio is sent."))
                        .font(.caption).foregroundStyle(TapePalette.ink).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(TapeCopy.text("Not now")) { model.needsConsent = false }.buttonStyle(.glass)
                        Button(TapeCopy.text("Allow and ask")) { Task { await model.allowClaude() } }
                            .buttonStyle(.glassProminent).tint(TapePalette.heads[3].opacity(0.8))
                            .accessibilityIdentifier("tape.claude.allow")
                    }
                }
            }
            if let summary = model.claudeSummary {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: summary).font(.subheadline).foregroundStyle(TapePalette.ink).fixedSize(horizontal: false, vertical: true)
                    ForEach(model.claudeChanges, id: \.self) { change in
                        Label { Text(verbatim: change) } icon: { Image(systemName: "circle.fill").imageScale(.small) }
                            .font(.caption).foregroundStyle(TapePalette.dim)
                    }
                }
                if model.canUndoClaude {
                    Button(TapeCopy.text("Back to how it was"), systemImage: "arrow.uturn.backward") { model.undoClaude() }
                        .buttonStyle(.glass)
                        .accessibilityIdentifier("tape.claude.undo")
                }
            }
        }
    }
}

// MARK: Sources

/// Load a take or a track of this song onto the selected tape.
struct TapeSourcesSheet: View {
    @Bindable var model: TapeLooperModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section(TapeCopy.text("Recorded takes")) {
                    if model.songSources.isEmpty {
                        Text(verbatim: TapeCopy.text("No recorded takes in this song yet.")).foregroundStyle(.secondary)
                    }
                    ForEach(model.songSources, id: \.id) { source in
                        Button { Task { await model.loadTake(source.id, title: source.title); dismiss() } } label: {
                            Label { Text(verbatim: source.title) } icon: { Image(systemName: "waveform") }
                        }
                    }
                }
                Section(TapeCopy.text("Tracks played by La Grilla")) {
                    ForEach(model.instrumentSources, id: \.id) { source in
                        Button { Task { await model.loadTrack(source.id, title: source.title); dismiss() } } label: {
                            Label { Text(verbatim: source.title) } icon: { Image(systemName: "pianokeys") }
                        }
                    }
                }
            }
            .overlay { if model.working { ProgressView().controlSize(.large) } }
            .disabled(model.working)
            .navigationTitle(TapeCopy.text("Onto the tape"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(TapeCopy.text("Cancel")) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: Pedals

/// Teach the tape your pedals: any Bluetooth page turner, keyboard key or MIDI foot controller.
struct TapePedalSheet: View {
    @Bindable var model: TapeLooperModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: TapeCopy.text("Tap a row, then press the pedal or key. Page turners work as keys, MIDI pedals send CC messages. Press, double press and hold can do different things."))
                        .font(.footnote).foregroundStyle(.secondary)
                    if let last = model.lastPedal {
                        LabeledContent(TapeCopy.text("Last pedal"), value: last)
                    }
                }
                ForEach(TapePedalAction.allCases) { action in
                    Section(TapeCopy.text(action.title)) {
                        ForEach(TapePedalGesture.allCases) { gesture in row(action, gesture) }
                    }
                }
                Section {
                    Button(TapeCopy.text("Back to the standard pedals"), role: .destructive) { model.resetPedals() }
                }
            }
            .navigationTitle(TapeCopy.text("Pedals and keys"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(TapeCopy.text("Done")) { model.learning = nil; dismiss() } } }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(phases: [.down, .up]) { press in
            guard let name = TapeKeys.name(press) else { return .ignored }
            return model.keyPress(name, down: press.phase == .down) ? .handled : .ignored
        }
    }

    private func row(_ action: TapePedalAction, _ gesture: TapePedalGesture) -> some View {
        let all = model.pedalMap.bindings.filter { $0.action == action && $0.gesture == gesture }.map { TapeKeys.title($0.input) }
        let bound = all.count > 1 ? [all[0] + " " + TapeCopy.format("+%d", all.count - 1)] : all
        let listening = model.learning == TapePedalLearn(action: action, gesture: gesture)
        return Button { model.startLearning(action, gesture: gesture); focused = true } label: {
            HStack {
                Text(verbatim: TapeCopy.text(gesture.title)).foregroundStyle(.primary)
                Spacer()
                if listening {
                    Text(verbatim: TapeCopy.text("Press it now…")).foregroundStyle(TapePalette.record)
                } else {
                    Text(verbatim: bound.isEmpty ? "—" : bound.joined(separator: ", ")).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .accessibilityIdentifier("tape.pedal.\(action.rawValue).\(gesture.rawValue)")
    }
}

// MARK: Stage

/// A full screen for the stage: huge buttons, nothing to touch by mistake, the screen never sleeps.
struct TapeStageView: View {
    @Bindable var model: TapeLooperModel
    @ScaledMetric(relativeTo: .largeTitle) private var mainFont: CGFloat = 44

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 18) {
                HStack {
                    Button {
                        if !model.stageLocked { model.stage = false }
                    } label: {
                        Image(systemName: "xmark").font(.title2.weight(.semibold)).frame(width: 52, height: 52)
                    }
                    .buttonStyle(.glass)
                    .opacity(model.stageLocked ? 0.25 : 1)
                    .accessibilityLabel(TapeCopy.text("Leave the stage screen"))
                    Spacer()
                    VStack(spacing: 2) {
                        Text(verbatim: modeText).font(.title2.weight(.heavy)).foregroundStyle(modeColor)
                        Text(verbatim: TapeCopy.format("Tape %d · bar %d · pass %d", model.deck.selected + 1, Int(model.bar) + 1, model.passes))
                            .font(.headline.monospacedDigit()).foregroundStyle(TapePalette.dim)
                    }
                    Spacer()
                    lockButton
                }
                Button(action: model.mainAction) {
                    ZStack {
                        Circle().fill(modeColor.opacity(0.22))
                        Circle().stroke(modeColor, lineWidth: 6)
                        Text(verbatim: mainTitle).font(.system(size: mainFont, weight: .heavy)).foregroundStyle(TapePalette.ink)
                            .minimumScaleFactor(0.5).padding(24)
                    }
                    .frame(maxWidth: 420, maxHeight: 420)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mainTitle)
                .accessibilityIdentifier("tape.stage.main")
                HStack(spacing: 14) {
                    big(TapeCopy.text("Undo"), "arrow.uturn.backward", TapePalette.heads[1]) { model.undoLayer() }
                    big(TapeCopy.text("Stop"), "stop.fill", TapePalette.ink) { model.playStop() }
                    big(TapeCopy.text("Scene"), "arrow.left.arrow.right", TapePalette.heads[3]) { model.nextScene() }
                }
                .disabled(model.stageLocked)
                .opacity(model.stageLocked ? 0.3 : 1)
                HStack(spacing: 14) {
                    big(model.recording ? TapeTime.text(model.recordingSeconds) : TapeCopy.text("Record it"), model.recording ? "stop.circle.fill" : "record.circle", TapePalette.record) {
                        if model.recording { Task { await model.stopRecording() } } else { model.startRecording() }
                    }
                    big(TapeCopy.text("Next tape"), "square.stack", TapePalette.tape) { model.perform(.nextTape) }
                    big(TapeCopy.text("Brake"), "tortoise.fill", TapePalette.heads[0]) { model.brake(!model.braking) }
                }
                .disabled(model.stageLocked)
                .opacity(model.stageLocked ? 0.3 : 1)
            }
            .padding(20)
        }
        .preferredColorScheme(.dark)
        .persistentSystemOverlays(.hidden)
    }

    private var lockButton: some View {
        Image(systemName: model.stageLocked ? "lock.fill" : "lock.open")
            .font(.title2.weight(.semibold)).frame(width: 52, height: 52)
            .background(Circle().fill(model.stageLocked ? TapePalette.record.opacity(0.35) : TapePalette.card))
            .foregroundStyle(TapePalette.ink)
            .onTapGesture { if !model.stageLocked { model.stageLocked = true; Luz.Haptics.selection() } }
            .onLongPressGesture(minimumDuration: 1) { if model.stageLocked { model.stageLocked = false; Luz.Haptics.selection() } }
            .accessibilityLabel(TapeCopy.text(model.stageLocked ? "Locked: hold to unlock" : "Lock everything but the big button"))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("tape.stage.lock")
    }

    private func big(_ title: String, _ symbol: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 34, weight: .semibold))
                Text(verbatim: title).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, minHeight: 110)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(TapePalette.card))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(tint.opacity(0.5), lineWidth: 2))
            .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var modeColor: Color {
        switch model.mode {
        case .recording, .overdubbing: TapePalette.record
        case .counting, .armed: TapePalette.heads[1]
        case .playing: TapePalette.heads[2]
        default: TapePalette.tape
        }
    }
    private var modeText: String {
        switch model.mode {
        case .empty: TapeCopy.text("Ready")
        case .armed: TapeCopy.text("listening…")
        case .counting: String(format: "%.1f s", model.secondsToStart)
        case .recording: TapeCopy.text("Recording")
        case .playing: TapeCopy.text("Playing")
        case .overdubbing: TapeCopy.text("Layering")
        default: TapeCopy.text("Stopped")
        }
    }
    private var mainTitle: String {
        switch model.mode {
        case .empty: TapeCopy.text("Record")
        case .armed, .counting: TapeCopy.text("Cancel")
        case .recording: TapeCopy.text("Close the loop")
        case .playing: TapeCopy.text("Layer")
        case .overdubbing: TapeCopy.text("Done")
        default: TapeCopy.text("Play")
        }
    }
}

// MARK: The recorded performance

/// The recorded performance: keep it in the song, throw it away, or make a vertical video for social media.
struct TapePerformanceCard: View {
    @Bindable var model: TapeLooperModel
    let take: TapePerformance

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "waveform.circle.fill").font(.title2).foregroundStyle(TapePalette.record)
                Text(verbatim: TapeCopy.format("Performance, %@", TapeTime.text(take.seconds))).font(.subheadline.weight(.semibold)).foregroundStyle(TapePalette.ink)
                Spacer()
            }
            HStack(spacing: 10) {
                Button(role: .destructive) { model.discardPerformance() } label: {
                    Label { Text(verbatim: TapeCopy.text("Discard")) } icon: { Image(systemName: "trash") }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                Button { Task { await model.keepPerformance() } } label: {
                    Label { Text(verbatim: TapeCopy.text("Add to the song")) } icon: { Image(systemName: "plus") }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent).tint(TapePalette.record)
                .disabled(model.working)
                .accessibilityIdentifier("tape.keep-capture")
            }
            if let progress = model.videoProgress {
                ProgressView(value: progress) { Text(verbatim: TapeCopy.text("Making the video…")).font(.caption) }.tint(TapePalette.heads[3])
            } else if let url = model.videoURL {
                ShareLink(item: url) {
                    Label { Text(verbatim: TapeCopy.text("Share the video")) } icon: { Image(systemName: "square.and.arrow.up") }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent).tint(TapePalette.heads[3].opacity(0.8))
                .accessibilityIdentifier("tape.share-video")
            } else {
                Button { Task { await model.makeVideo() } } label: {
                    Label { Text(verbatim: TapeCopy.text("Make a video for social media")) } icon: { Image(systemName: "film") }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .accessibilityIdentifier("tape.video")
            }
        }
        .padding(12)
        .background(TapePalette.well, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
