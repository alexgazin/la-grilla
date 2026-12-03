import MusicDomain
import SwiftUI

/// 59 · The 58 sound bank became the instrument browser (`InstrumentBrowser`). This keeps its name
/// for any screen that still presents it on its own: the browser in its own navigation, closing
/// itself after "Use".
struct SoundBankView: View {
    @Environment(\.dismiss) private var dismiss
    let session: Session
    let trackID: UUID

    var body: some View {
        NavigationStack {
            InstrumentBrowser(session: session, mode: .assign(trackID), onFinish: { dismiss() })
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(.mint)
    }
}

/// 59 · "Your own sound" (BUILD59_DESIGN §1.2 point 7): the family-own-sound cover with the 58
/// rows inside: an instrument from one recorded or imported note, SoundFont import, the bank and
/// its programs (found by the browser's search too).
struct OwnSoundSection: View {
    @Bindable var state: BrowserState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SmallHeading(text: "Your own sound")
            VStack(alignment: .leading, spacing: 0) {
                ArtCover(asset: "family-own-sound", symbol: "waveform.badge.mic", width: nil, height: 100, corner: 10).padding(8)
                // I31: an instrument from one recorded or imported sound.
                NavigationLink(value: BrowserRoute.sampler) {
                    row(Label("Instrument from a sound", systemImage: "waveform.badge.mic"))
                }
                .buttonStyle(.plain)
                .disabled(state.applying || state.importing)
                .accessibilityIdentifier("sound-bank.sampler")
                Text("Record or import one note; it plays on every key.").font(.caption).foregroundStyle(Color.muted).padding(.horizontal, 12)
                divider
                Button { state.showImporter = true } label: { row(Label("Import SoundFont", systemImage: "square.and.arrow.down")) }
                    .buttonStyle(.plain)
                    .disabled(state.importing || state.applying)
                    .accessibilityIdentifier("sound-bank.import")
                if state.importing { ProgressView("Importing sound bank…").padding(12) }
                if !state.banks.isEmpty { bankPicker }
                Text("Import an .sf2 bank, audition a sound, then use it on this track.").font(.caption).foregroundStyle(Color.muted)
                    .padding(.horizontal, 12).padding(.bottom, 12)
            }
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.outline, lineWidth: 0.75) }
        }
        .onChange(of: state.bankID) { _, _ in
            state.stopAudition()
            if case .program? = state.selection { state.selection = nil }
        }
    }

    private var divider: some View { Rectangle().fill(Color.outline.opacity(0.6)).frame(height: 0.5).padding(.vertical, 6) }

    private func row(_ label: some View) -> some View {
        HStack {
            label.font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(Color.muted)
        }
        .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
    }

    private var bankPicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("Sound bank", selection: $state.bankID) {
                ForEach(state.banks) { item in Text(item.name).tag(Optional(item.id)) }
            }
            .pickerStyle(.menu).disabled(state.applying).padding(.horizontal, 12).frame(minHeight: 44)
            if let bank = state.bank {
                ForEach(bank.programs.filter { program in program.bank != 128 }.prefix(24), id: \.self) { program in
                    programRow(program)
                }
            }
        }
    }

    private func programRow(_ program: SoundBankProgram) -> some View {
        let item = BrowserItem.program(program)
        let selected = state.selection == item
        return Button { state.selection = item; state.error = nil } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: program.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                Text("Bank \(Int(program.bank)) · Program \(Int(program.program) + 1)").font(.caption.monospacedDigit()).foregroundStyle(Color.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(.horizontal, 12)
            .background(selected ? Color.mint.opacity(0.08) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(item.rowIdentifier)
    }
}
