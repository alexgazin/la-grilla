import AVFoundation
import MusicDomain
import SwiftUI
import UniformTypeIdentifiers

struct SoundBankView: View {
    private enum Choice: Equatable {
        case included(FactoryInstrument)
        case imported(SoundBankProgram)

        var name: String {
            switch self {
            case .included(let instrument): instrument.displayName
            case .imported(let program): program.name
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let session: Session
    let trackID: UUID
    let projectID: UUID
    let revision: Int

    @State private var banks: [ImportedSoundBank] = []
    @State private var bankID: UUID?
    @State private var showImporter = false
    @State private var importing = false
    @State private var applying = false
    @State private var applyTask: Task<Void, Never>?
    @State private var selection: Choice?
    @State private var error: String?
    @State private var auditionTask: Task<Void, Never>?
    @State private var auditionChoice: Choice?
    @State private var search = ""
    @State private var output: URL?
    @State private var player: AVAudioPlayer?
    /// U53 · U54: starred and recently used instruments, on this device.
    @AppStorage("sounds.favorites") private var favoritesRaw = ""
    @AppStorage("sounds.recent") private var recentRaw = ""
    private var favorites: Favorites { Favorites(favoritesRaw) }
    private var recent: [FactoryInstrument] { RecentItems(recentRaw).ids.compactMap(FactoryInstrument.init(rawValue:)).filter(\.isListed) }

    private var bank: ImportedSoundBank? { banks.first { $0.id == bankID } }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matchingIncluded: [FactoryInstrument] {
        let found = FactoryInstrument.listed.filter { SoundIndex.matches(name: $0.displayName, id: $0.rawValue, query: query) }
        guard !query.isEmpty else { return found }
        return found.sorted { SoundIndex.score(name: $0.displayName, id: $0.rawValue, query: query) > SoundIndex.score(name: $1.displayName, id: $1.rawValue, query: query) }
    }
    private var starred: [FactoryInstrument] { matchingIncluded.filter { favorites.contains($0.rawValue) } }
    private var matchingPrograms: [SoundBankProgram] {
        (bank?.programs ?? []).filter { matches($0.name) }
    }
    private func matches(_ name: String) -> Bool { query.isEmpty || name.localizedStandardContains(query) }

    var body: some View {
        NavigationStack {
            List {
                // I31: an instrument from one recorded or imported sound.
                Section {
                    NavigationLink {
                        MelodicSamplerView(session: session, trackID: trackID, projectID: projectID, revision: revision) { dismiss() }
                    } label: { Label("Instrument from a sound", systemImage: "waveform.badge.mic") }
                    .accessibilityIdentifier("sound-bank.sampler")
                    .disabled(applying || importing)
                } footer: { Text("Record or import one note; it plays on every key.") }
                if !starred.isEmpty {
                    Section("Favorites") {
                        ForEach(starred) { instrument in
                            soundRow(.included(instrument), identifier: "sound-bank.favorite.\(instrument.id)")
                        }
                    }
                }
                if query.isEmpty && !recent.isEmpty {
                    Section("Recently used") {
                        ForEach(recent) { instrument in
                            soundRow(.included(instrument), identifier: "sound-bank.recent.\(instrument.id)")
                        }
                    }
                }
                // 58: recordings, models rendered on this iPhone and synths, each row with its badge.
                ForEach(FactoryInstrument.Family.allCases, id: \.self) { family in
                    familySection(family)
                }
                Section {
                    Button { showImporter = true } label: { Label("Import SoundFont", systemImage: "square.and.arrow.down") }
                        .disabled(importing || applying).accessibilityIdentifier("sound-bank.import")
                    if importing { ProgressView("Importing sound bank…") }
                    if !banks.isEmpty {
                        Picker("Sound bank", selection: $bankID) {
                            ForEach(banks) { item in Text(item.name).tag(Optional(item.id)) }
                        }.disabled(applying)
                    }
                } footer: {
                    Text("Import an .sf2 bank, audition a sound, then use it on this track.")
                }
                if !matchingPrograms.isEmpty {
                    Section("Instruments") {
                        ForEach(matchingPrograms, id: \.self) { program in
                            let detail = Text("Bank \(Int(program.bank)) · Program \(Int(program.program) + 1)")
                            soundRow(.imported(program), detail: detail,
                                     identifier: "sound-bank.program.\(program.bank).\(program.program)", assignable: program.bank != 128)
                        }
                    }
                }
                if matchingPrograms.isEmpty && matchingIncluded.isEmpty {
                    Text("No matching instruments").foregroundStyle(Color.muted)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.ink)
            .navigationTitle("Sound banks")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search: 808, warm keys, бас…")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            // 58: the one lime action floats on a bar without its own fill.
            .safeAreaBar(edge: .bottom) { applyBar }
        }
        .tint(.mint)
        .task { await refreshBanks() }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [UTType(filenameExtension: "sf2") ?? .data]) { result in
            stopAudition()
            switch result {
            case .success(let url): importBank(url)
            case .failure(let failure): error = failure.localizedDescription
            }
        }
        .onChange(of: bankID) { _, _ in
            stopAudition()
            if case .imported = selection { selection = nil }
        }
        .onChange(of: search) { _, _ in
            if let selection, !matches(selection.name) { self.selection = nil }
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { stopAudition() } }
        .onDisappear { stopAudition(); applyTask?.cancel() }
    }

    private var applyBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error { Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(Color.record) }
            Button {
                if let selection { apply(selection, bank: bank) }
            } label: {
                Group {
                    if applying { ProgressView("Preparing instrument…") } else { Text("Use instrument") }
                }
                .glassActionLabel(prominent: true)
            }
            .luzFloatingAction(prominent: true)
            .disabled(selection == nil || importing || applying)
            .accessibilityIdentifier("sound-bank.apply")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    /// 58: one section of factory instruments; recordings explain their velocity layers below.
    @ViewBuilder private func familySection(_ family: FactoryInstrument.Family) -> some View {
        let members = matchingIncluded.filter { instrument in instrument.family == family }
        if !members.isEmpty {
            SwiftUI.Section {
                ForEach(members) { instrument in
                    soundRow(.included(instrument), identifier: "sound-bank.\(family.rawValue).\(instrument.id)")
                }
            } header: {
                Text(LocalizedStringKey(family.title))
            } footer: {
                if family == .recorded { Text("Soft notes sound softer, not just quieter.") }
            }
        }
    }

    private func soundRow(_ choice: Choice, detail: Text? = nil, identifier: String, assignable: Bool = true) -> some View {
        let active = auditionChoice == choice
        let selected = selection == choice
        return HStack(spacing: 8) {
            Button { selection = choice; error = nil } label: {
                HStack(spacing: 12) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.mint : Color.muted)
                    if case .included(let instrument) = choice {
                        InstrumentArtwork(instrument: instrument)
                            .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius:9,style:.continuous))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(choice.name).font(.headline).foregroundStyle(Color.studioText)
                        if let detail { detail.font(.caption.monospacedDigit()).foregroundStyle(Color.muted) }
                        if case .included(let instrument) = choice { CapsuleLabel(text: instrument.badge) }
                    }
                    Spacer(minLength: 0)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .disabled(!assignable || applying)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .accessibilityIdentifier(identifier)
            Button {
                if active { stopAudition() } else { audition(choice, bank: bank) }
            } label: {
                if active && player == nil { ProgressView() }
                else { Image(systemName: active ? "stop.fill" : "speaker.wave.2").foregroundStyle(Color.mint).contentTransition(.symbolEffect(.replace)) }
            }
            .buttonStyle(.plain)
            .frame(width: 44, height: 44)
            .disabled(applying)
            .accessibilityLabel(active ? "Stop preview" : "Hear sound")
            .accessibilityValue(choice.name)
            if case .included(let instrument) = choice {
                let starredNow = favorites.contains(instrument.rawValue)
                Button {
                    var next = favorites; next.toggle(instrument.rawValue); favoritesRaw = next.stored
                    Luz.Haptics.selection()
                } label: {
                    Image(systemName: starredNow ? "star.fill" : "star").foregroundStyle(starredNow ? Color.harmony : Color.muted)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain).frame(width: 40, height: 44)
                .accessibilityLabel(LocalizedStringKey(starredNow ? "Remove from favorites" : "Add to favorites"))
                .accessibilityValue(choice.name)
                .accessibilityIdentifier(identifier + ".star")
            }
        }
    }

    private func apply(_ choice: Choice, bank: ImportedSoundBank?) {
        stopAudition()
        error = nil
        applying = true
        applyTask = Task {
            defer { applying = false }
            do {
                switch choice {
                case .included(let instrument):
                    // 58: a studio sound builds its bank first; it never falls back silently.
                    try await session.assignFactoryInstrument(instrument, trackID: trackID, projectID: projectID, revision: revision)
                case .imported(let program):
                    guard let bank else { throw SoundBankError.invalid }
                    let sound = try await SoundBankLibrary.shared.prepareInstrument(program, in: bank)
                    try Task.checkCancellation()
                    try await session.assignSounds([(nil, sound)], trackID: trackID, projectID: projectID, revision: revision)
                }
                if case .included(let instrument) = choice { var used = RecentItems(recentRaw); used.use(instrument.rawValue); recentRaw = used.stored }
                dismiss()
            } catch is CancellationError {
                return
            } catch { self.error = error.localizedDescription }
        }
    }

    private func refreshBanks() async {
        do {
            banks = try await SoundBankLibrary.shared.list()
            if bankID == nil { bankID = banks.first?.id }
        } catch { self.error = error.localizedDescription }
    }

    private func importBank(_ url: URL) {
        error = nil
        importing = true
        Task {
            defer { importing = false }
            do {
                let imported = try await SoundBankLibrary.shared.importBank(from: url)
                banks.append(imported)
                banks.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                bankID = imported.id
            } catch { self.error = error.localizedDescription }
        }
    }

    private func audition(_ choice: Choice, bank: ImportedSoundBank?) {
        stopAudition()
        error = nil
        auditionChoice = choice
        auditionTask = Task {
            do {
                let rendered: URL
                switch choice {
                case .included(let instrument):
                    rendered = try await SoundBankLibrary.shared.auditionFactoryInstrument(instrument)
                case .imported(let program):
                    guard let bank else { throw SoundBankError.invalid }
                    rendered = try await SoundBankLibrary.shared.audition(program, in: bank)
                }
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: rendered)
                    return
                }
                output = rendered
                guard session.ensureAudio() else { throw SoundBankError.cannotRender }
                let audition = try AVAudioPlayer(contentsOf: rendered)
                audition.volume = 0.65
                guard audition.play() else { throw SoundBankError.cannotRender }
                player = audition
                try await Task.sleep(for: .seconds(audition.duration))
                stopAudition()
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                stopAudition()
            }
        }
    }

    private func stopAudition() {
        auditionTask?.cancel()
        auditionTask = nil
        player?.stop()
        player = nil
        if let output { try? FileManager.default.removeItem(at: output) }
        output = nil
        auditionChoice = nil
    }
}
