import SwiftUI
import MusicDomain

// MARK: - 60 · Processing: the track inspector (design §1.4; architect A1.6; manager decisions; group A)
//
// Pushed from the track card (`audio.fx.N`), or opened on it from the Mixer's processing slot. The
// preset grid is 2 × 4 (manager decision): the six chain presets (Clean, Pop, Rap, Warm, Radio,
// Lo-fi) and group G's Vocoder and Talkbox; "Wide double" is a separate doubling button, not a
// preset. Then the four chain slots in their fixed order, the room and echo sends, and a
// loudness-matched A/B. Everything applies at once, one undo a touch; there is no bottom bar and no
// lime action. Processing never changes the recording.

/// 60 · Group G's vocoder and talkbox (Voice 2.0) take the grid's last row. G's domain lives on
/// `AudioTrack.vocoder`; at integration G sets `isOn` and `apply` (one line each). Until then the
/// two tiles are shown but disabled.
@MainActor enum VocoderTiles {
    enum Kind: CaseIterable { case vocoder, talkbox }
    static var isOn: (AudioTrack, Kind) -> Bool = { _, _ in false }
    /// Turns `kind` on for the track (nil: off), as one undoable edit.
    static var apply: ((Session, UUID, Kind?) -> Void)?
}

/// 60 · What the inspector and the track card say about a track's processing.
enum ChainEditing {
    static let presets: [(preset: VocalChainPreset, id: String, art: String, line: String)] = [
        (.clean, "clean-vocal", "preset-clean-vocal", "Even and clear"), (.pop, "pop", "preset-pop", "Bright and up front"),
        (.rap, "rap", "preset-rap", "Tight and punchy"), (.warm, "warm", "preset-warm", "Soft, no harshness"),
        (.radio, "radio", "preset-radio", "Narrow and dense, on air"), (.lofi, "lofi", "preset-lofi", "Dusty and narrow"),
    ]

    static func title(_ preset: VocalChainPreset) -> String { VocalCopy.text(preset.title) }

    /// True when the chain's slots differ from the preset it started from.
    static func edited(_ chain: AudioInsertChain) -> Bool {
        guard let preset = chain.preset else { return false }
        var plain = chain; plain.bypass = nil
        return plain != preset.chain
    }

    /// "No processing", "Clean vocal" or "Clean vocal · edited".
    static func presetTitle(_ chain: AudioInsertChain?) -> String {
        guard let chain, chain.bypass != true, hasSlots(chain) else { return VocalCopy.text("No processing") }
        guard let preset = chain.preset else { return VocalCopy.text("Processing") }
        return edited(chain) ? VocalCopy.format("%@ · edited", title(preset)) : title(preset)
    }

    static func hasSlots(_ chain: AudioInsertChain) -> Bool {
        chain.highPassHz != nil || chain.eq != nil || chain.deesser != nil || chain.compressor != nil || (chain.saturation ?? 0) > 0
    }

    /// The room send heard: the track's own, else the studio table (vocal 8/16/24 %, instrument
    /// 8/18/30 % for dry, a little and spacious); 0 for a track from before 60 (no sends).
    static func room(_ track: AudioTrack, project: Project) -> Double {
        guard let sends = track.sends else { return 0 }
        if let room = sends.room { return room }
        let space = project.proposedStudioMix.room
        let vocal = track.kind != .instrument
        switch space {
        case .dry: return 0.08
        case .little: return vocal ? 0.16 : 0.18
        case .spacious: return vocal ? 0.24 : 0.30
        }
    }

    /// "Clean vocal · room 20%" or "No processing".
    static func summary(_ track: AudioTrack, project: Project) -> String {
        let chain = presetTitle(track.inserts)
        guard track.sends != nil else { return chain }
        return VocalCopy.format("%@ · room %@", chain, VocalCopy.percent(room(track, project: project)))
    }

    /// A preset as the track's chain and sends (nil: no processing, the sends stay).
    static func apply(_ preset: VocalChainPreset?, to track: inout AudioTrack) {
        guard let preset else { track.inserts = nil; return }
        track.inserts = preset.chain
        track.sends = preset.sends
    }

    // Knob mappings (design §1.4): each slot shows one to three simple controls over its parameters.
    static func evenness(_ compressor: Compressor?) -> Double { compressor.map { max(0, min(1, ($0.ratio - 1) / 7)) } ?? 0 }
    static func compressor(evenness amount: Double, from base: Compressor?) -> Compressor {
        var value = base ?? Compressor(thresholdDB: -20, ratio: 2, attackMs: 10, releaseMs: 120, makeupDB: 3)
        value.ratio = 1 + 7 * amount; value.thresholdDB = -10 - 20 * amount; value.makeupDB = min(24, 2 + 7 * amount)
        return value
    }
    static func clarityBand(_ eq: StudioEQ) -> Int { eq.bands.firstIndex { $0.filter == .bell && (2_000...5_000).contains($0.frequency) } ?? 1 }
    static func airBand(_ eq: StudioEQ) -> Int { eq.bands.firstIndex { $0.filter == .highShelf } ?? 3 }
}

struct InsertChainView: View {
    @Bindable var session: Session
    let trackID: UUID
    @State private var open: Set<String> = []
    @State private var playing: Side?
    @State private var match: (key: CompareKey, offsetDB: Double, lufs: Double)?
    @State private var held = false
    @State private var previousDouble: DoubleSettings??
    @Environment(\.dynamicTypeSize) private var typeSize

    enum Side { case a, b }
    struct CompareKey: Equatable { var inserts: AudioInsertChain?; var double: DoubleSettings?; var gain: Double }

    private var lane: Int { session.project.audioTracks?.firstIndex { $0.id == trackID } ?? 0 }
    private var track: AudioTrack? { session.project.audioTracks?.first { $0.id == trackID } }
    private var chain: AudioInsertChain? { track?.inserts }
    private var compareKey: CompareKey { CompareKey(inserts: chain, double: track?.double, gain: track?.gain ?? 0) }

    var body: some View {
        List {
            presetSection
            doubleSection
            chainSection
            sendsSection
            compareSection
            SwiftUI.Section {} footer: {
                Text(VocalCopy.text("Processing plays live and in exports. The recording stays as it is.")).font(.caption)
            }
        }
        .navigationTitle(Text(verbatim: track?.name ?? VocalCopy.text("Processing")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44) }
                    .accessibilityLabel("Undo").disabled(!session.history.canUndo).accessibilityIdentifier("audio.undo")
            }
        }
        .task(id: compareKey) { await measure() }
        .onDisappear { if playing != nil { session.endHarmonyPreview(); playing = nil } }
    }

    // MARK: Presets

    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2) }

    private var presetSection: some View {
        SwiftUI.Section {
            Button { edit { ChainEditing.apply(nil, to: &$0) } } label: {
                Text(VocalCopy.text("No processing")).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(StudioQuietButtonStyle())
            .accessibilityAddTraits(chain == nil ? .isSelected : [])
            .accessibilityIdentifier("fx.preset.none")
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(ChainEditing.presets, id: \.id) { item in presetTile(item.preset, id: item.id, art: item.art, line: item.line) }
                vocoderTile(.vocoder)
                vocoderTile(.talkbox)
            }
            if let chain, let preset = chain.preset, ChainEditing.edited(chain) {
                HStack {
                    Text(VocalCopy.format("%@ · edited", ChainEditing.title(preset))).font(.caption).foregroundStyle(Color.muted)
                    Spacer()
                    Button(VocalCopy.text("Restore preset")) { edit { track in track.inserts = preset.chain } }
                        .frame(minHeight: 44).accessibilityIdentifier("fx.preset.revert")
                }
            }
        } header: {
            SmallHeading(verbatim: VocalCopy.text("Preset"))
        }
        .listRowBackground(Color.panel)
    }

    private func presetTile(_ preset: VocalChainPreset, id: String, art: String, line: String) -> some View {
        let selected = chain?.preset == preset && chain?.bypass != true
        let title = selected && ChainEditing.edited(chain!) ? VocalCopy.format("%@ · edited", ChainEditing.title(preset)) : ChainEditing.title(preset)
        return PresetTile(asset: art, title: title, line: VocalCopy.text(line), selected: selected) {
            guard !held else { return }
            edit { track in ChainEditing.apply(preset, to: &track) }
        }
        .holdToPreview(suppressTap: $held, start: { audition(preset) }, stop: { session.endHarmonyPreview() })
        .accessibilityIdentifier("fx.preset.\(id)")
    }

    private func vocoderTile(_ kind: VocoderTiles.Kind) -> some View {
        let on = track.map { VocoderTiles.isOn($0, kind) } ?? false
        let isVocoder = kind == .vocoder
        return PresetTile(asset: isVocoder ? "preset-vocoder" : "preset-talkbox", title: VocalCopy.text(isVocoder ? "Vocoder" : "Talkbox"),
                          line: VocalCopy.text(isVocoder ? "Sings your chords" : "A synth that talks"), selected: on) {
            VocoderTiles.apply?(session, trackID, on ? nil : kind)
        }
        .disabled(VocoderTiles.apply == nil)
        .accessibilityIdentifier(isVocoder ? "fx.preset.vocoder" : "fx.preset.talkbox")
    }

    /// Four bars of this track alone, with `preset`, while a tile is held.
    private func audition(_ preset: VocalChainPreset) -> Bool {
        var candidate = session.project
        guard let t = candidate.audioTracks?.firstIndex(where: { $0.id == trackID }) else { return false }
        ChainEditing.apply(preset, to: &candidate.audioTracks![t])
        return session.holdPreview(solo(candidate, t), range: previewRange, samples: session.audio.samples)
    }

    // MARK: Wide double

    private var doubleSection: some View {
        let on = track?.double?.mode == .artificial
        return SwiftUI.Section {
            PresetTile(asset: "preset-wide-double", title: VocalCopy.text("Wide double"), line: VocalCopy.text("A wider voice: copies left and right"), selected: on) {
                edit { track in
                    if on { track.double = previousDouble ?? nil }
                    else { previousDouble = .some(track.double); track.double = DoubleSettings(mode: .artificial, cents: 12, delayMs: 22, width: 0.6) }
                }
            }
            .accessibilityIdentifier("fx.preset.wide-double")
        }
        .listRowBackground(Color.panel)
    }

    // MARK: Chain

    private var chainSection: some View {
        SwiftUI.Section {
            ChainSlotRow(id: "eq", title: VocalCopy.text("EQ"), summary: VocalCopy.text("Removes rumble, adds clarity"), on: eqOn, open: binding("eq"), power: { setEQ(!eqOn) }) { eqKnobs }
            ChainSlotRow(id: "deesser", title: VocalCopy.text("De-esser"), summary: VocalCopy.text("Softens “s” and “sh”"), on: chain?.deesser != nil, open: binding("deesser"),
                         power: { setDeesser(chain?.deesser == nil) }) { deesserKnob }
            ChainSlotRow(id: "compressor", title: VocalCopy.text("Compressor"), summary: VocalCopy.text("Evens out the level"), on: chain?.compressor != nil, open: binding("compressor"),
                         power: { setCompressor(chain?.compressor == nil) }) { compressorKnob }
            ChainSlotRow(id: "saturation", title: VocalCopy.text("Saturation"), summary: VocalCopy.text("Warmth and density"), on: (chain?.saturation ?? 0) > 0, open: binding("saturation"),
                         power: { setSaturation((chain?.saturation ?? 0) == 0) }) { saturationKnob }
        } header: {
            SmallHeading(verbatim: VocalCopy.text("Chain"))
        }
        .listRowBackground(Color.panel)
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { open.contains(id) }, set: { value in if value { open.insert(id) } else { open.remove(id) } })
    }

    private var eqOn: Bool { chain?.eq != nil || chain?.highPassHz != nil }

    private var eqKnobs: some View {
        let eq = chain?.eq ?? StudioEQ()
        return HStack(spacing: 12) {
            knob("Rumble", value: chain?.highPassHz ?? 80, range: 40...200, id: "fx.eq.rumble", format: { "\(Int($0)) Hz" }) { value in mix { chain in chain.highPassHz = value } }
            knob("Clarity", value: eq.bands[ChainEditing.clarityBand(eq)].gain, range: -6...6, id: "fx.eq.clarity", format: { String(format: "%+.1f dB", $0) }) { value in
                mix { chain in var bands = chain.eq ?? StudioEQ(); let index = ChainEditing.clarityBand(bands); bands.bands[index] = EQBand(.bell, 3_500, value, 1); chain.eq = bands }
            }
            knob("Air", value: eq.bands[ChainEditing.airBand(eq)].gain, range: -6...6, id: "fx.eq.air", format: { String(format: "%+.1f dB", $0) }) { value in
                mix { chain in var bands = chain.eq ?? StudioEQ(); let index = ChainEditing.airBand(bands); bands.bands[index] = EQBand(.highShelf, 10_000, value); chain.eq = bands }
            }
        }
    }

    private var deesserKnob: some View {
        HStack(spacing: 12) {
            knob("Sibilance", value: (chain?.deesser?.maxReductionDB ?? 6) / 12, range: 0...1, id: "fx.deesser.amount", format: { VocalCopy.percent($0) }) { value in
                mix { chain in var d = chain.deesser ?? DeEsser(frequency: 6_500, thresholdDB: -30, maxReductionDB: 6); d.maxReductionDB = 12 * value; chain.deesser = d }
            }
            ReductionMeter(audio: session.audio, lane: lane, deesser: true).accessibilityIdentifier("fx.deesser.meter")
        }
    }

    private var compressorKnob: some View {
        HStack(spacing: 12) {
            knob("Evenness", value: ChainEditing.evenness(chain?.compressor), range: 0...1, id: "fx.compressor.amount",
                 format: { amount in VocalCopy.percent(amount) + " · " + String(format: "%.0f:1", 1 + 7 * amount) }) { value in
                mix { chain in chain.compressor = ChainEditing.compressor(evenness: value, from: chain.compressor) }
            }
            ReductionMeter(audio: session.audio, lane: lane, deesser: false).accessibilityIdentifier("fx.compressor.meter")
        }
    }

    private var saturationKnob: some View {
        knob("Warmth", value: chain?.saturation ?? 0, range: 0...1, id: "fx.saturation.amount", format: { VocalCopy.percent($0) }) { value in mix { chain in chain.saturation = value } }
    }

    private func knob(_ key: String, value: Double, range: ClosedRange<Double>, id: String, format: @escaping (Double) -> String, set: @escaping (Double) -> Void) -> some View {
        LuzKnob(title: VocalCopy.key(key), value: Binding(get: { value }, set: { newValue in set(newValue) }), range: range, defaultValue: value, format: format,
                onEditingChanged: { editing in if !editing { session.mixerGesture = false } }, identifier: id)
    }

    // MARK: Sends

    private var sendsSection: some View {
        SwiftUI.Section {
            if let track {
                let room = ChainEditing.room(track, project: session.project)
                sendSlider(VocalCopy.text("Room"), value: room, id: "fx.room") { value in sends { send in send.room = value } }
                Text(VocalCopy.format("The same room as the Studio mix: %@ right now.", NSLocalizedString(session.project.proposedStudioMix.room.title, comment: "Studio room")))
                    .font(.caption).foregroundStyle(Color.muted)
                if session.project.studioMix == nil { studioOffNotice }
                sendSlider(VocalCopy.text("Echo"), value: track.sends?.delay ?? 0, id: "fx.echo") { value in sends { send in send.delay = value } }
                Text(VocalCopy.text("1/8 at the song's tempo")).font(.caption).foregroundStyle(Color.muted)
            }
        } header: {
            SmallHeading(verbatim: VocalCopy.text("Sends"))
        }
        .listRowBackground(Color.panel)
    }

    private var studioOffNotice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "music.note.house").foregroundStyle(Color.mint).accessibilityHidden(true)
            Text(VocalCopy.text("The Studio room is off, so the send is silent.")).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            Button(VocalCopy.text("Turn Studio on")) { session.mixerImmediate { p in p.setStudioMix(p.proposedStudioMix) } }
                .font(StudioTypography.action).foregroundStyle(Color.mint).frame(minHeight: 44)
                .accessibilityIdentifier("fx.room.studio-on")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fx.room.studio-off")
    }

    private func sendSlider(_ title: String, value: Double, id: String, set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack { Text(verbatim: title); Spacer(); Text(verbatim: VocalCopy.percent(value)).font(.body.monospacedDigit()).foregroundStyle(Color.muted) }
            Slider(value: Binding(get: { value }, set: { newValue in set(newValue) }), in: 0...1, onEditingChanged: { editing in if !editing { session.mixerGesture = false } })
                .accessibilityLabel(Text(verbatim: title)).accessibilityValue(Text(verbatim: VocalCopy.percent(value))).accessibilityIdentifier(id)
        }
    }

    // MARK: Compare

    private var compareSection: some View {
        SwiftUI.Section {
            HStack(spacing: 8) {
                sideButton(.a, VocalCopy.text("A · Dry"), id: "fx.a")
                sideButton(.b, VocalCopy.text("B · Processed"), id: "fx.b")
                if playing != nil {
                    Button { session.endHarmonyPreview(); playing = nil } label: { Image(systemName: "stop.fill").frame(width: 48, height: 48) }
                        .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.cell)).accessibilityLabel("Stop preview").accessibilityIdentifier("fx.stop")
                }
            }
            if let match, match.key == compareKey, match.lufs.isFinite {
                Text(VocalCopy.format("Loudness matched: both %@ LUFS", String(format: "%.1f", match.lufs).replacingOccurrences(of: "-", with: "−")))
                    .font(.caption).foregroundStyle(Color.muted)
            }
        }
        .listRowBackground(Color.panel)
    }

    private func sideButton(_ side: Side, _ title: String, id: String) -> some View {
        let on = playing == side
        return Button { play(side) } label: {
            Text(verbatim: title).font(StudioTypography.action).foregroundStyle(on ? Color.ink : Color.studioText)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(on ? Color.mint : Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
        }
        .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.cell))
        .accessibilityValue(Text(LocalizedStringKey(on ? "playing" : "not playing")))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    /// The bars an A/B and a preset preview play: four from where the track first sounds.
    private var previewRange: Range<Int> {
        let starts = (track?.clips.map(\.start) ?? []) + (track?.takeGroups ?? []).map(\.start)
        let start = (starts.min() ?? session.section.start) / barTicks * barTicks
        return start ..< min(session.project.length, start + 4 * barTicks)
    }

    private func solo(_ project: Project, _ index: Int) -> Project {
        var candidate = project
        for t in candidate.audioTracks!.indices { candidate.audioTracks![t].solo = t == index; candidate.audioTracks![t].mute = false }
        return candidate
    }

    /// The A side: the chain bypassed and the doubling off, its level raised or lowered to the B side's loudness.
    private func candidate(_ side: Side, offset: Double) -> Project? {
        var candidate = session.project
        guard let t = candidate.audioTracks?.firstIndex(where: { $0.id == trackID }) else { return nil }
        if side == .a {
            var dry = candidate.audioTracks![t].inserts ?? AudioInsertChain(); dry.bypass = true
            candidate.audioTracks![t].inserts = dry
            candidate.audioTracks![t].double = nil
            candidate.audioTracks![t].gain = max(-61, min(6, candidate.audioTracks![t].gain + offset))
        }
        return solo(candidate, t)
    }

    private func play(_ side: Side) {
        let offset = match?.key == compareKey ? match?.offsetDB ?? 0 : 0
        guard let project = candidate(side, offset: offset), session.holdPreview(project, range: previewRange, samples: session.audio.samples) else { return }
        playing = side
    }

    /// Renders both sides offline (this track alone, the preview bars) and measures their loudness
    /// (BS.1770): the A side is raised or lowered to the B side's.
    private func measure() async {
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled, let a = candidate(.a, offset: 0), let b = candidate(.b, offset: 0) else { return }
        let key = compareKey, range = previewRange, samples = session.audio.samples, takes = session.audio.takeSource
        let measured = await Task.detached(priority: .utility) { () -> (Double, Double)? in
            func loudness(_ project: Project) async -> Double? {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("chain-ab-" + UUID().uuidString + ".wav")
                defer { try? FileManager.default.removeItem(at: url) }
                guard (try? await OfflineRenderer.render(project, to: url, range: range, samples: samples, takes: takes)) != nil,
                      let wav = try? LoudnessMeter.readWAV(url) else { return nil }
                return LoudnessMeter.measure(channels: wav.channels, rate: wav.rate).integratedLUFS
            }
            guard let dry = await loudness(a), let wet = await loudness(b) else { return nil }
            return (dry, wet)
        }.value
        guard !Task.isCancelled, let measured, measured.0.isFinite, measured.1.isFinite else { return }
        match = (key, max(-12, min(12, measured.1 - measured.0)), measured.1)
    }

    // MARK: Edits (one undo a touch; knob and slider drags coalesce into one)

    private func edit(_ change: @escaping (inout AudioTrack) -> Void) {
        session.edit { p in
            guard let index = p.audioTracks?.firstIndex(where: { track in track.id == trackID }) else { return }
            change(&p.audioTracks![index])
            AudioTrackEditing.normalize(&p)
        }
    }

    private func mix(_ change: @escaping (inout AudioInsertChain) -> Void) {
        session.mixerEdit { p in
            guard let index = p.audioTracks?.firstIndex(where: { track in track.id == trackID }) else { return }
            var value = p.audioTracks![index].inserts ?? AudioInsertChain()
            change(&value)
            p.audioTracks![index].inserts = value
            AudioTrackEditing.normalize(&p)
        }
    }

    private func sends(_ change: @escaping (inout AudioSends) -> Void) {
        session.mixerEdit { p in
            guard let index = p.audioTracks?.firstIndex(where: { track in track.id == trackID }) else { return }
            var value = p.audioTracks![index].sends ?? AudioSends()
            change(&value)
            p.audioTracks![index].sends = value
            AudioTrackEditing.normalize(&p)
        }
    }

    private func slot(_ change: @escaping (inout AudioInsertChain, VocalChainParameters?) -> Void) {
        edit { track in
            var value = track.inserts ?? AudioInsertChain()
            change(&value, value.preset?.parameters)
            track.inserts = value
        }
    }

    private func setEQ(_ on: Bool) {
        slot { chain, preset in
            chain.highPassHz = on ? (preset?.highPassHz ?? 80) : nil
            chain.eq = on ? (preset?.eq ?? StudioEQ()) : nil
        }
    }
    private func setDeesser(_ on: Bool) { slot { chain, preset in chain.deesser = on ? (preset?.deesser ?? DeEsser(frequency: 6_500, thresholdDB: -30, maxReductionDB: 6)) : nil } }
    private func setCompressor(_ on: Bool) { slot { chain, preset in chain.compressor = on ? (preset?.compressor ?? ChainEditing.compressor(evenness: 0.3, from: nil)) : nil } }
    private func setSaturation(_ on: Bool) { slot { chain, preset in chain.saturation = on ? max(0.2, preset?.saturation ?? 0) : nil } }
}

/// A preset cover tile: 48 pt art, the name and one line; a lime ring and a check when chosen.
struct PresetTile: View {
    let asset: String
    let title: String
    let line: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                LuzArtTile(asset: asset, symbol: "waveform", shape: RoundedRectangle(cornerRadius: 10, style: .continuous), side: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText).lineLimit(2)
                    Text(verbatim: line).font(.caption).foregroundStyle(Color.muted).lineLimit(2)
                }
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.mint).accessibilityHidden(true) }
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous)
                    .strokeBorder(selected ? Color.mint : Color.outline.opacity(0.7), lineWidth: selected ? 2 : 0.75)
            }
            .opacity(enabled ? 1 : 0.42)
        }
        .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.card))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// 60 · `ChainSlotRow`: a power button (lime when on), the slot's name and summary, and a disclosure
/// with up to three knobs.
struct ChainSlotRow<Knobs: View>: View {
    let id: String
    let title: String
    let summary: String
    let on: Bool
    @Binding var open: Bool
    let power: () -> Void
    @ViewBuilder let knobs: () -> Knobs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button(action: power) {
                    Image(systemName: "power").font(.headline).foregroundStyle(on ? Color.mint : Color.muted).frame(width: 44, height: 44)
                }
                .buttonStyle(StudioQuietButtonStyle(radius: 22))
                .accessibilityLabel(Text(verbatim: title))
                .accessibilityValue(Text(LocalizedStringKey(on ? "On" : "Off")))
                .accessibilityIdentifier("fx.slot.\(id).on")
                Button { withAnimation(reduceMotion ? nil : Luz.Motion.morph) { open.toggle() } } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: title).foregroundStyle(Color.studioText)
                            Text(verbatim: summary).font(.caption).foregroundStyle(Color.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.down").rotationEffect(.degrees(open ? 0 : -90)).foregroundStyle(Color.muted).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(open ? .isSelected : [])
                .accessibilityIdentifier("fx.slot.\(id)")
            }
            if open { knobs().disabled(!on).padding(.leading, 54) }
        }
    }
}

/// The LED meter by the de-esser and the compressor while the song plays: "reducing 3 dB", six
/// segments, read from the lane meter 15 times a second (never the audio thread).
struct ReductionMeter: View {
    let audio: AudioController
    let lane: Int
    let deesser: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 15)) { _ in
            let meter = audio.laneMeter(lane)
            let reduction = audio.playing ? Double(-(deesser ? meter.deessGainDB : meter.compGainDB)) : 0
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 2) {
                    ForEach(0..<6, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 2).fill(Double(index) < reduction / 2 ? Color.mint : Color.raised).frame(width: 8, height: 10)
                    }
                }
                Text(VocalCopy.format("reducing %@", String(format: "%.0f dB", max(0, reduction)))).font(.caption2).foregroundStyle(Color.muted)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
