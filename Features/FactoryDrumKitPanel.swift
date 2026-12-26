import AVFoundation
import MusicDomain
import SwiftUI

struct FactoryDrumKitPanel: View {
    let session: Session
    let load: (FactoryDrumKit) -> Void

    @State private var kit: FactoryDrumKit = .pocket
    @State private var preview: Task<Void, Never>?
    @State private var player: AVAudioPlayer?
    @State private var error: String?
    @State private var lastAuditionSeconds: Double = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StudioSegments(title: "Factory kits", selection: $kit,
                           options: [(.pocket, "Pocket"), (.dusty, "Dusty"), (.coast, "Coast")])
            LabeledContent("More kits") {
                Picker("More kits", selection: $kit) {
                    ForEach(FactoryDrumKit.allCases, id: \.self) { kit in Text(verbatim: kit.title).tag(kit) }
                }.pickerStyle(.menu).labelsHidden().accessibilityIdentifier("pad-samples.more-kits")
            }
            Text(description)
                .font(.subheadline)
                .foregroundStyle(Color.muted)
                .fixedSize(horizontal: false, vertical: true)
            if typeSize.isAccessibilitySize {
                VStack(spacing: 8) { controls }
            } else {
                HStack(spacing: 8) { controls }
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(Color.record)
            }
        }
        .onChange(of: kit) { _, _ in stopPreview(); error = nil; lastAuditionSeconds = 0 }
        .onChange(of: scenePhase) { _, phase in if phase == .background { stopPreview() } }  // 84: not for Control Center
        .onDisappear { stopPreview() }
    }

    @ViewBuilder private var controls: some View {
        Button {
            if preview == nil { playPreview() } else { stopPreview() }
        } label: {
            actionLabel(preview == nil ? "Audition beat" : "Stop preview",
                        symbol: preview == nil ? "play.fill" : "stop.fill", primary: false)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pad-samples.preview-kit")
        .accessibilityValue(Text(verbatim: auditionValue))
        Button {
            stopPreview()
            load(kit)
        } label: {
            actionLabel(applyTitle, symbol: "square.grid.3x3.fill", primary: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(kit == .pocket ? "pad-samples.pocket-kit" : "pad-samples.load-" + kit.rawValue)
    }

    private func actionLabel(_ title: LocalizedStringKey, symbol: String, primary: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline.weight(.semibold))
        .multilineTextAlignment(.center)
        .foregroundStyle(primary ? Color.ink : Color.studioText)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(primary ? Color.mint : Color.ink, in: RoundedRectangle(cornerRadius:StudioMetrics.controlRadius,style:.continuous))
        .contentShape(Rectangle())
    }

    private var auditionValue: String {
        if session.runtimeTraceEnabled {
            return "kit=\(kit.rawValue) duration=\(lastAuditionSeconds) revision=\(session.project.revision)"
        }
        guard lastAuditionSeconds > 0 else { return "" }
        return Duration.seconds(lastAuditionSeconds).formatted(.units(allowed: [.seconds], width: .wide))
    }

    private var description: LocalizedStringKey { LocalizedStringKey(kit.brief) }

    private var applyTitle: LocalizedStringKey {
        switch kit {
        case .pocket: "Load Pocket Kit"
        case .dusty: "Load Dusty Kit"
        case .coast: "Load Coast Kit"
        case .trap808: "Load 808 Trap Kit"
        case .house: "Load House Kit"
        case .brushes: "Load Brushes Kit"
        case .world: "Load World Kit"
        default: "Load \(kit.title) kit"
        }
    }

    private func playPreview() {
        stopPreview()
        error = nil
        let selected = kit
        preview = Task {
            do {
                let wave = try await DrumSamplePreparation.shared.previewBeat(for: selected)
                try Task.checkCancellation()
                guard session.ensureAudio() else { throw SampleError.unavailable }
                let audio = try AVAudioPlayer(data: wave)
                guard audio.play() else { throw SampleError.unavailable }
                player = audio
                lastAuditionSeconds = audio.duration
                try await Task.sleep(for: .seconds(audio.duration))
                stopPreview()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                stopPreview()
            }
        }
    }

    private func stopPreview() {
        preview?.cancel()
        preview = nil
        player?.stop()
        player = nil
    }
}

extension DrumSamplePreparation {
    func previewBeat(for kit: FactoryDrumKit) throws -> Data {
        try kit.previewWAV()
    }
}

// MARK: - 59 · The drum track's kit card (BUILD59_DESIGN §2.2)

/// "Kit": the cover, the kit's name and tier badge and "16 pads · 3 with your own samples", opening
/// the kit browser; under it "Give the pads back to the kit" while pads keep their own samples.
struct RecordedKitCard: View {
    let session: Session
    let track: Track
    let enabled: Bool
    let open: () -> Void

    private var kit: InstrumentEntry? { KitPads.kit(of: track) }

    var body: some View {
        let own = track.studioKitOwnPads ?? []
        VStack(alignment: .leading, spacing: 6) {
            Button(action: open) { label(own: own) }
                .buttonStyle(StudioQuietButtonStyle(radius: Luz.Radius.card)).disabled(!enabled)
                .accessibilityIdentifier("sound.kit")
            if kit != nil, !own.isEmpty {
                Button("Give the pads back to the kit") { giveBack() }
                    .buttonStyle(StudioActionStyle(prominent: false)).disabled(!enabled)
                    .accessibilityIdentifier("sound.kit.reset-own")
            }
        }
    }

    private func label(own: [Int]) -> some View {
        HStack(spacing: 12) {
            InstrumentThumbnail(asset: kit.map { entry in BrowserItem.catalog(entry.id).artwork } ?? InstrumentFamily.drumKit.artwork,
                                symbol: "square.grid.2x2.fill")
            VStack(alignment: .leading, spacing: 4) {
                Text("Kit").font(.caption).foregroundStyle(Color.muted)
                Text(verbatim: TrackSoundNames.current(track)).font(.headline).foregroundStyle(Color.studioText).lineLimit(2)
                TrackTierBadge(session: session, track: track)
                if let kit {
                    Text(verbatim: String.localizedStringWithFormat(NSLocalizedString("%lld pads · %lld with your own samples", comment: "Kit card"),
                                                                    Int64(kit.range.count), Int64(own.count)))
                        .font(.caption).foregroundStyle(Color.muted)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
        }
        .padding(12).frame(minHeight: 76)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).strokeBorder(Color.outline.opacity(0.75), lineWidth: 0.5) }
    }

    /// One Undo: the kit plays every pad it has again.
    private func giveBack() {
        let id = track.id
        session.edit { project in
            guard let index = project.tracks.firstIndex(where: { candidate in candidate.id == id }) else { throw SampleError.stale }
            project.tracks[index].studioKitOwnPads = nil
        }
    }
}
