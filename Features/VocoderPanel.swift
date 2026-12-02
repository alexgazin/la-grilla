import SwiftUI
import MusicDomain

/// 60 · Voice 2.0 (group G, design §21.5): the vocoder and talkbox on an audio track's chain. The two preset tiles
/// join the inspector's grid (group A's `InsertChainView` hosts them, 2×4 with the six chain presets); the slot is
/// the chain's fifth link, after saturation. The carrier is the song's chords through our synths (group K's insert);
/// nil on the track = off and the 54 sound.
private func voiceText(_ key: String) -> String { NSLocalizedString(key, tableName: "Voice", comment: "Vocoder") }

/// The two tiles ("Vocoder", "Talkbox") for the inspector's preset grid.
struct VocoderPresetTiles: View {
    @Bindable var session: Session
    let trackID: UUID

    var body: some View {
        tile(.vocoderChoir, art: "preset-vocoder", title: "Vocoder", detail: "Your voice plays the song's chords", id: "fx.preset.vocoder")
        tile(.talkbox, art: "preset-talkbox", title: "Talkbox", detail: "A synth that speaks your words", id: "fx.preset.talkbox")
    }

    private var current: VocoderSettings? { session.project.audioTracks?.first { $0.id == trackID }?.vocoder }

    private func tile(_ preset: VocoderSettings.Preset, art: String, title: String, detail: String, id: String) -> some View {
        let settings = VocoderSettings.preset(preset)
        let selected = current?.enabled == true && current?.kind == settings.kind && current?.carrier == settings.carrier
        return Button { VocoderEditing.set(settings, track: trackID, session: session) } label: {
            VStack(alignment: .leading, spacing: 6) {
                if ArtPlate.exists(art) {
                    Image(art).resizable().scaledToFill().frame(height: 64).frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous)).accessibilityHidden(true)
                } else {
                    Image(systemName: preset == .talkbox ? "mouth" : "waveform.path").font(.title2).foregroundStyle(Color.mint)
                        .frame(maxWidth: .infinity, minHeight: 64).accessibilityHidden(true)
                }
                Text(LocalizedStringKey(title), tableName: "Voice").font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                Text(LocalizedStringKey(detail), tableName: "Voice").font(.caption).foregroundStyle(Color.muted).lineLimit(2)
            }
            .padding(10).frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(selected ? Color.mint : Color.outline.opacity(0.7), lineWidth: selected ? 1.5 : 0.75) }
        }
        .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.card))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// The chain's fifth link (`fx.slot.vocoder`): on/off, Vocoder/Talkbox, the carrier, Mix, Brightness, Glide.
struct VocoderSlot: View {
    @Bindable var session: Session
    let trackID: UUID
    @State private var expanded = false

    private var settings: VocoderSettings? { session.project.audioTracks?.first { $0.id == trackID }?.vocoder }
    private var on: Bool { settings?.enabled == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if expanded || on, let settings { controls(settings) }
        }
        .padding(12)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fx.slot.vocoder")
    }

    private var header: some View {
        HStack {
            Button { expanded.toggle() } label: {
                Label { Text(LocalizedStringKey(settings?.kind.titleKey ?? "Vocoder"), tableName: "Voice") } icon: { Image(systemName: "waveform.path") }
                    .font(StudioTypography.action).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(StudioQuietButtonStyle())
            Toggle(isOn: Binding(get: { on }, set: { value in
                var next = settings ?? VocoderSettings.preset(.vocoderChoir)
                next.enabled = value
                VocoderEditing.set(value || settings != nil ? next : nil, track: trackID, session: session)
            })) { Text("Vocoder", tableName: "Voice") }
                .labelsHidden()
                .accessibilityLabel(Text("Vocoder", tableName: "Voice"))
                .accessibilityValue(Text(on ? "On" : "Off", tableName: "Voice"))
                .accessibilityIdentifier("fx.slot.vocoder.on")
        }
    }

    @ViewBuilder private func controls(_ settings: VocoderSettings) -> some View {
        StudioSegments(title: LocalizedStringKey(voiceText("Vocoder")), selection: Binding(get: { settings.kind }, set: { kind in
            var next = settings; next.kind = kind; VocoderEditing.set(next, track: trackID, session: session)
        }), options: [(VocoderKind.vocoder, LocalizedStringKey(voiceText("Vocoder"))), (.talkbox, LocalizedStringKey(voiceText("Talkbox")))], identifier: "fx.vocoder.kind")
        carrierMenu(settings)
        if session.project.vocoderHasNoChords(), settings.carrier == .chords {
            LuzNotice(kind: .info, text: LocalizedStringKey(String(format: voiceText("No chords in these bars, so the carrier holds %@."), Chord.roots[((session.project.keyRoot % 12) + 12) % 12])))
                .accessibilityIdentifier("fx.vocoder.no-chords")
        }
        HStack(spacing: 16) {
            knob("Mix", value: settings.mix, range: 0...1, id: "fx.vocoder.mix") { var next = settings; next.mix = $0; return next }
            knob("Brightness", value: settings.brightness, range: 0...1, id: "fx.vocoder.bright") { var next = settings; next.brightness = $0; return next }
            knob("Glide", value: settings.glide, range: 0...0.5, id: "fx.vocoder.glide") { var next = settings; next.glide = $0; return next }
        }
        Text("Live, like live tune: wired headphones only.", tableName: "Voice").font(.caption).foregroundStyle(Color.muted)
    }

    private func carrierMenu(_ settings: VocoderSettings) -> some View {
        Menu {
            ForEach(VocoderCarrier.allCases, id: \.self) { carrier in
                Button { var next = settings; next.carrier = carrier; VocoderEditing.set(next, track: trackID, session: session) } label: {
                    Text(LocalizedStringKey(carrier.titleKey), tableName: "Voice")
                }
            }
            Divider()
            ForEach(VocoderSound.allCases, id: \.self) { sound in
                Button { var next = settings; next.sound = sound; VocoderEditing.set(next, track: trackID, session: session) } label: {
                    Text(LocalizedStringKey(sound.titleKey), tableName: "Voice")
                }
            }
        } label: {
            Text(verbatim: String(format: voiceText("Carrier: %1$@ · %2$@"), voiceText(settings.carrier.titleKey), voiceText(settings.sound.titleKey)))
                .font(.footnote).foregroundStyle(Color.studioText).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .accessibilityIdentifier("fx.vocoder.carrier")
    }

    private func knob(_ title: String, value: Double, range: ClosedRange<Double>, id: String, change: @escaping (Double) -> VocoderSettings) -> some View {
        LuzKnob(title: LocalizedStringKey(voiceText(title)), value: Binding(get: { value }, set: { VocoderEditing.set(change($0), track: trackID, session: session, gesture: true) }),
                range: range, defaultValue: value, format: { String(format: "%.0f%%", ($0 - range.lowerBound) / (range.upperBound - range.lowerBound) * 100) },
                identifier: id)
    }
}

/// "Processing · Vocoder" for the mixer's processing slot (design §21.5).
enum VocoderEditing {
    @MainActor static func set(_ settings: VocoderSettings?, track: UUID, session: Session, gesture: Bool = false) {
        let apply: (inout Project) throws -> Void = { project in
            guard var tracks = project.audioTracks, let index = tracks.firstIndex(where: { $0.id == track }) else { return }
            tracks[index].vocoder = settings
            project.audioTracks = tracks
        }
        if gesture { session.mixerEdit(apply) } else { session.edit(apply) }
    }

    static func mixerTitle(_ settings: VocoderSettings?) -> String? {
        guard let settings, settings.enabled else { return nil }
        return voiceText(settings.kind == .vocoder ? "Processing · Vocoder" : "Processing · Talkbox")
    }
}
