import SwiftUI
import UIKit
import MusicDomain

/// 59 · Sound packs (BUILD59_DESIGN §3): what the packs are, how much room they take, cellular
/// downloads, and every pack with its state and one 44 pt action. Pushed inside the navigation of
/// the instrument browser, the family page, Export and Settings › Storage (no stack of its own).
/// Only as the root of the `.soundPacks` sheet (the song's tier notice) does it bring a stack, for
/// its title, Done and the pack detail. `session.packsFocus` names the packs the song or Export
/// needs ("For this song" and the one lime action). Content is matte; only the bottom bar's
/// buttons are glass.
struct SoundPacksView: View {
    @Bindable var session: Session
    @State private var manager = PackManager.shared
    /// Decided once: presented as the `.soundPacks` sheet, not pushed into someone's stack.
    @State private var sheetRoot: Bool
    @AppStorage("packs.intro.dismissed") private var introDismissed = false
    @State private var detail: String?
    @State private var askDownloadAll = false
    @State private var askRemoveAll = false
    /// 61 · T: the stems model's detail (models are listed apart from the sound library).
    @State private var showStemsModel = false

    init(session: Session) {
        _session = Bindable(session)
        _sheetRoot = State(initialValue: session.sheet == .soundPacks)
    }

    var body: some View {
        if sheetRoot {
            NavigationStack {
                screen.toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { session.sheet = nil }.accessibilityIdentifier("packs.done") }
                }
            }
            .tint(.mint)
        } else {
            screen
        }
    }

    private var focus: [String] { session.packsFocus ?? [] }

    private var screen: some View {
        ScrollViewReader { proxy in
            List {
                notices
                if !introDismissed { SoundPacksIntro { withAnimation(Luz.Motion.snap) { introDismissed = true } } }
                SwiftUI.Section { PackStorageMeter(packs: manager.installedBytes, builtIn: PackManager.builtInBytes, free: manager.freeBytes ?? 0) }
                cellularSection
                StemsModelSection(open: { showStemsModel = true })   // 61 · T: model packs in their own section
                packSection("Downloading", .downloading)
                packSection("For this song", .forSong)
                packSection("Downloaded", .downloaded).id(PackGroup.downloaded)
                packSection("packs.available", .available)
            }
            .luzForm()
            .modifier(PackStorageAlert(manager: manager) { withAnimation(Luz.Motion.snap) { proxy.scrollTo(PackGroup.downloaded, anchor: .top) } })
        }
        .navigationTitle("Sound packs")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $detail) { id in SoundPackDetailView(packID: id, inSong: songPackIDs.contains(id)) }
        .navigationDestination(isPresented: $showStemsModel) { StemsModelDetailView() }
        .toolbar { ToolbarItem(placement: .primaryAction) { moreMenu } }
        .safeAreaBar(edge: .bottom) { forSongBar }
        .modifier(PackCellularDialog(manager: manager))
        .confirmationDialog(Text(verbatim: downloadAllTitle), isPresented: $askDownloadAll, titleVisibility: .visible) {
            Button(downloadAllTitle) { manager.downloadAll() }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(Text("Remove all packs"), isPresented: $askRemoveAll, titleVisibility: .visible) {
            Button("Remove all packs", role: .destructive) { manager.removeAll() }
            Button("Cancel", role: .cancel) {}
        }
        .task { await manager.start() }
    }

    // MARK: Sections

    @ViewBuilder private var notices: some View {
        if !manager.online {
            SwiftUI.Section {
                LuzNotice(kind: .info, symbol: "wifi.slash", text: "Offline. Built-in versions still work; downloads resume on their own.")
                    .accessibilityIdentifier("packs.offline")
            }
        }
        if let notice = manager.notice {
            SwiftUI.Section { PackNoticeRow(manager: manager, notice: notice) }
        }
        if manager.catalogStatus == .failed || !manager.hasSource {
            SwiftUI.Section {
                LuzEmptyState(symbol: "shippingbox", title: "Couldn't get the list of packs", detail: "Check the internet. Downloaded packs and built-in sounds work.",
                              action: (title: "Try again", run: { Task { await manager.loadCatalog() } }))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("packs.empty")
            }
        }
    }

    private var cellularSection: some View {
        SwiftUI.Section {
            Picker("Cellular downloads", selection: Binding(get: { manager.cellularPolicy }, set: { policy in manager.setCellularPolicy(policy) })) {
                ForEach(CellularPolicy.allCases, id: \.self) { policy in Text(LocalizedStringKey(policy.titleKey)).tag(policy) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("packs.cellular")
        } footer: {
            Text("iOS manages the downloads and may pause them in Low Power Mode or on a weak connection.")
        }
    }

    @ViewBuilder private func packSection(_ title: LocalizedStringKey, _ group: PackGroup) -> some View {
        let packs = manager.catalog.filter { pack in self.group(of: pack) == group }
        if !packs.isEmpty {
            SwiftUI.Section {
                ForEach(packs) { pack in
                    SoundPackRow(manager: manager, pack: pack) { detail = pack.id }
                }
            } header: {
                Text(title)
            }
        }
    }

    // MARK: Grouping and the toolbar

    enum PackGroup: Hashable { case downloading, forSong, downloaded, available }

    /// Downloading: in progress, or failed and retrying. Downloaded: on the iPhone (also damaged,
    /// or a failed update). For this song: asked for and not there. Available: the rest.
    private func group(of pack: SoundPack) -> PackGroup {
        let state = manager.packState(pack.id)
        let installed = manager.machine.installedVersions[pack.id] != nil
        if state.isInProgress { return .downloading }
        switch state {
        case .installed, .updateAvailable, .damaged, .removing: return .downloaded
        case .failed where installed: return .downloaded
        case .failed(_, retryable: true): return .downloading
        default: return focus.contains(pack.id) ? .forSong : .available
        }
    }

    private var songPackIDs: Set<String> { Set(SoundPackNeeds.packIDs(for: session.project)) }

    private var downloadAllTitle: String {
        // The packs `downloadAll()` starts: a failed pack sits under "Downloading" but is downloaded again too (build 61
        // showed "Download all · 0 KB" while six packs had failed).
        let bytes = manager.catalog.filter { pack -> Bool in
            switch manager.packState(pack.id) {
            case .available, .updateAvailable, .failed: return true
            default: return false
            }
        }.reduce(Int64(0)) { $0 + $1.downloadBytes }
        return String(format: NSLocalizedString("Download all · %@", comment: "Sound packs menu"), PackCopy.bytes(bytes))
    }

    private var moreMenu: some View {
        // U30 menu: packs — how they work, download all, remove all (last, red)
        Menu {
            Button { withAnimation(Luz.Motion.snap) { introDismissed = false } } label: { Label("How packs work", systemImage: "questionmark.circle") }
                .accessibilityIdentifier("packs.how")
            Button { askDownloadAll = true } label: { Label(downloadAllTitle, systemImage: "arrow.down.circle") }
                .accessibilityIdentifier("packs.download-all")
            Button(role: .destructive) { askRemoveAll = true } label: { Label("Remove all packs", systemImage: "trash") }
                .accessibilityIdentifier("packs.remove-all")
        } label: {
            Image(systemName: "ellipsis.circle").frame(minWidth: StudioMetrics.hitTarget, minHeight: StudioMetrics.hitTarget)
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("packs.more")
        // U30 end
    }

    /// The one lime action, only when the song or Export asked for packs that are not installed.
    @ViewBuilder private var forSongBar: some View {
        let packs = manager.catalog.filter { pack in self.group(of: pack) == .forSong }
        if !packs.isEmpty {
            Button {
                for pack in packs { manager.userDownload(pack.id) }
            } label: {
                Text(verbatim: String(format: NSLocalizedString("Download %lld packs · %@", comment: "Sound packs for the song"), Int64(packs.count),
                                      PackCopy.bytes(packs.reduce(Int64(0)) { $0 + $1.downloadBytes })))
                    .glassActionLabel(prominent: true)
            }
            .luzFloatingAction(prominent: true)
            .accessibilityIdentifier("packs.for-song")
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }
}

// MARK: - First run

/// The first-run card: the packs-hero art, what light and full versions are, Got it.
private struct SoundPacksIntro: View {
    let dismiss: () -> Void

    var body: some View {
        SwiftUI.Section {
            VStack(alignment: .leading, spacing: 12) {
                if ArtPlate.exists("packs-hero") { ArtPlate(asset: "packs-hero", height: 120) }
                Text("Light and full versions").font(StudioTypography.title)
                line("bolt", "Light versions are built in: they play right away, offline.")
                line("square.stack.3d.up", "Full packs add every note, every velocity layer, key release and the room they were recorded in.")
                line("arrow.down.circle", "Download a pack once, remove it with one tap. Songs don't change; they just sound fuller.")
                Button("Got it", action: dismiss)
                    .buttonStyle(StudioActionStyle(prominent: false))
                    .accessibilityIdentifier("packs.intro.dismiss")
            }
            .padding(.vertical, 8)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("packs.intro")
        }
    }

    private func line(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        Label { Text(text).font(.callout).foregroundStyle(Color.studioText) } icon: { Image(systemName: symbol).foregroundStyle(Color.mint) }
    }
}

// MARK: - Storage

/// Packs, built-in sounds and free space as one opaque 8 pt bar with a caption; read as one
/// element. Functional drawing, not decoration.
struct PackStorageMeter: View {
    let packs: Int64
    let builtIn: Int64
    let free: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geometry in bar(width: geometry.size.width) }
                .frame(height: 8)
            Text(verbatim: String(format: NSLocalizedString("Packs %@ · Built-in %@ · Free %@", comment: "Storage legend"),
                                  PackCopy.bytes(packs), PackCopy.bytes(builtIn), PackCopy.bytes(free)))
                .font(StudioTypography.detail)
                .foregroundStyle(Color.muted)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("Packs use %@, built-in sounds %@, %@ free", comment: "Storage meter"),
                                                  PackCopy.bytes(packs), PackCopy.bytes(builtIn), PackCopy.bytes(free))))
        .accessibilityIdentifier("packs.storage")
    }

    private func bar(width: CGFloat) -> some View {
        let total = Double(max(1, packs + builtIn + free))
        return HStack(spacing: 0) {
            Rectangle().fill(Color.studioText.opacity(0.6)).frame(width: width * CGFloat(Double(packs) / total))
            Rectangle().fill(Color.muted).frame(width: width * CGFloat(Double(builtIn) / total))
            Rectangle().fill(Color.outline)
        }
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

// MARK: - Rows

/// One pack: cover, name, state (two lines at most) with a 4 pt progress bar while it downloads,
/// and the state's 44 pt action, a separate VoiceOver element. Tapping the row opens the detail.
struct SoundPackRow: View {
    let manager: PackManager
    let pack: SoundPack
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) { label }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: manager.title(of: pack) + ", " + status))
                .accessibilityIdentifier("packs.row." + pack.id)
            PackStateControl(manager: manager, pack: pack)
        }
        .padding(.vertical, 4)
    }

    private var status: String { PackCopy.status(pack, manager: manager) }

    private var label: some View {
        HStack(spacing: 12) {
            LuzArtTile(asset: pack.coverFamily?.artwork ?? "packs-hero", symbol: "shippingbox",
                       shape: RoundedRectangle(cornerRadius: 12, style: .continuous), side: 56)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: manager.title(of: pack)).font(.headline).foregroundStyle(Color.studioText)
                Text(verbatim: status).font(.caption).foregroundStyle(statusColor).lineLimit(2)
                if let fraction = PackCopy.progress(manager.packState(pack.id)) {
                    ProgressView(value: fraction).tint(.mint)
                        .animation(reduceMotion ? nil : .linear(duration: 0.2), value: fraction)
                }
                if case .downloading = manager.packState(pack.id) {
                    Text("You can leave the app; the download continues. Setup finishes next time you open it.")
                        .font(StudioTypography.detail).foregroundStyle(Color.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private var statusColor: Color {
        switch manager.packState(pack.id) {
        case .failed(.integrity, _), .damaged: .record
        default: .muted
        }
    }
}

/// The state's action (BUILD59_DESIGN §3.4), a spinner while checking, installing or removing,
/// or a check mark when installed.
struct PackStateControl: View {
    let manager: PackManager
    let pack: SoundPack

    var body: some View {
        let state = manager.packState(pack.id)
        Group {
            if let action = PackCopy.action(for: state, pack: pack, manager: manager) {
                PackActionButton(action: action, value: PackCopy.progress(state).map { fraction in PackCopy.percent(fraction) })
            } else if case .installed = state {
                Image(systemName: "checkmark.circle").font(StudioTypography.icon).foregroundStyle(Color.mint)
                    .accessibilityHidden(true)
            } else {
                ProgressView().accessibilityHidden(true)
            }
        }
        .frame(width: StudioMetrics.hitTarget, height: StudioMetrics.hitTarget)
    }
}

/// One action of a pack: symbol, identifier, spoken label and what it does.
struct PackAction {
    let symbol: String
    let identifier: String
    let label: String
    var tint: Color = .mint
    let run: () -> Void
}

struct PackActionButton: View {
    let action: PackAction
    var value: String?

    var body: some View {
        Button(action: action.run) {
            Image(systemName: action.symbol)
                .font(StudioTypography.icon)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(action.tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: StudioMetrics.hitTarget, height: StudioMetrics.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(verbatim: action.label))
        .accessibilityValue(Text(verbatim: value ?? ""))
        .accessibilityIdentifier(action.identifier)
    }
}

/// "Pack ready" and "Couldn't stop it" (BUILD59_DESIGN §3.4); they go after a few seconds.
private struct PackNoticeRow: View {
    let manager: PackManager
    let notice: PackManager.Notice

    var body: some View {
        content
            .task(id: text) {
                try? await Task.sleep(for: .seconds(5))
                if manager.notice == notice { manager.notice = nil }
            }
    }

    @ViewBuilder private var content: some View {
        switch notice {
        case .ready:
            LuzNotice(kind: .info, symbol: "checkmark.circle", text: LocalizedStringKey(text)).accessibilityIdentifier("packs.ready")
        case .cancelFailed:
            LuzNotice(kind: .caution, text: LocalizedStringKey(text)).accessibilityIdentifier("packs.cancel-failed")
        }
    }

    private var text: String {
        switch notice {
        case .ready(let id):
            let title = manager.pack(id).map { pack in manager.title(of: pack) } ?? id
            return String(format: NSLocalizedString("%@ pack is ready. The song plays full versions from the next bar.", comment: "Sound pack ready"), title)
        case .cancelFailed:
            return NSLocalizedString("Couldn't stop it. Try again.", comment: "Sound pack cancel failed")
        }
    }
}

// MARK: - Detail

/// A pack in full (BUILD59_DESIGN §3.5): art, sizes (download, on iPhone, extra during install,
/// free now), the instruments inside, source and licence, state, Remove; the bottom bar holds the
/// lime Download / Update / Retry / Repair, or glass Stop and Pause while it downloads.
struct SoundPackDetailView: View {
    let packID: String
    /// The open song uses the pack (the remove dialog says the song switches at the next bar).
    var inSong = false
    @State private var manager = PackManager.shared
    @State private var confirmRemove = false
    @State private var confirmStop = false

    var body: some View {
        if let pack = manager.pack(packID) {
            content(pack)
        } else {
            LuzEmptyState(symbol: "shippingbox", title: "This pack isn't available right now. Try later.")
        }
    }

    private func content(_ pack: SoundPack) -> some View {
        List {
            SwiftUI.Section { PackDetailHeader(manager: manager, pack: pack) }
            SwiftUI.Section {
                PackSizeRows(manager: manager, pack: pack)
            } header: {
                Text("Size")
            } footer: {
                Text("On iPhone the pack is stored uncompressed so notes play without delay. It never touches your songs.")
            }
            insideSection(pack)
            sourceSection(pack)
            stateSection(pack)
        }
        .luzForm()
        .accessibilityIdentifier("packs.detail." + pack.id)
        .navigationTitle(Text(verbatim: manager.title(of: pack)))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) { PackDetailBar(manager: manager, pack: pack, stop: { confirmStop = true }) }
        .confirmationDialog(Text(verbatim: removeTitle(pack)), isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove pack", role: .destructive) { manager.remove(pack.id) }.accessibilityIdentifier("packs.remove.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: removeMessage(pack))
        }
        .confirmationDialog(Text("Stop the download? What's downloaded is deleted; you can start again any time."), isPresented: $confirmStop,
                            titleVisibility: .visible) {
            Button("Stop", role: .destructive) { manager.cancel(pack.id) }.accessibilityIdentifier("packs.stop.confirm")
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder private func insideSection(_ pack: SoundPack) -> some View {
        if !pack.instruments.isEmpty {
            SwiftUI.Section {
                ForEach(pack.instruments, id: \.self) { instrument in
                    PackInstrumentRow(pack: pack, instrument: instrument, full: manager.packState(pack.id).isPlayable)
                }
            } header: {
                Text("Inside")
            }
        }
    }

    @ViewBuilder private func sourceSection(_ pack: SoundPack) -> some View {
        if let source = pack.source {
            SwiftUI.Section {
                Text(verbatim: PackCopy.source(source, license: pack.license)).font(.callout)
            } header: {
                Text("Source")
            }
        }
    }

    private func stateSection(_ pack: SoundPack) -> some View {
        SwiftUI.Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: PackCopy.status(pack, manager: manager)).font(.callout).foregroundStyle(Color.studioText)
                if let fraction = PackCopy.progress(manager.packState(pack.id)) { ProgressView(value: fraction).tint(.mint) }
            }
            .accessibilityElement(children: .combine)
            if removable(pack) {
                Button("Remove pack", role: .destructive) { confirmRemove = true }
                    .frame(minHeight: StudioMetrics.hitTarget)
                    .accessibilityIdentifier("packs.remove." + pack.id)
            }
        }
    }

    private func removable(_ pack: SoundPack) -> Bool {
        switch manager.packState(pack.id) {
        case .installed, .updateAvailable, .damaged: true
        case .failed: manager.machine.installedVersions[pack.id] != nil
        default: false
        }
    }

    private func removeTitle(_ pack: SoundPack) -> String {
        String(format: NSLocalizedString("Remove the %@ pack?", comment: "Remove pack"), manager.title(of: pack))
    }

    private func removeMessage(_ pack: SoundPack) -> String {
        let frees = String(format: NSLocalizedString("Frees %@. Songs stay the same and play light versions. You can download it again any time.",
                                                     comment: "Remove pack"), PackCopy.bytes(PackCopy.installedSize(pack, manager: manager)))
        guard inSong else { return frees }
        return frees + " " + NSLocalizedString("The song switches to light versions from the next bar.", comment: "Remove pack")
    }
}

private struct PackDetailHeader: View {
    let manager: PackManager
    let pack: SoundPack

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let art = pack.coverFamily?.artwork, ArtPlate.exists(art) { ArtPlate(asset: art, height: 120) }
            Text(verbatim: manager.title(of: pack)).font(StudioTypography.title)
            Text(verbatim: String(format: NSLocalizedString("%lld instruments · version %lld", comment: "Sound pack detail"),
                                  Int64(pack.instruments.count), Int64(pack.version)))
                .font(.callout).foregroundStyle(Color.muted)
        }
        .padding(.vertical, 4)
    }
}

/// Both sizes, honestly: the download, what it uses on the iPhone, the extra room the install
/// needs while the download is still there, and the free space now.
private struct PackSizeRows: View {
    let manager: PackManager
    let pack: SoundPack

    var body: some View {
        LabeledContent("Download", value: PackCopy.bytes(pack.downloadBytes))
        LabeledContent("Uses on iPhone", value: PackCopy.bytes(PackCopy.installedSize(pack, manager: manager)))
        LabeledContent("Extra during install", value: String(format: NSLocalizedString("up to %@", comment: "Sound pack size"), PackCopy.bytes(pack.downloadBytes)))
        LabeledContent("Free now", value: PackCopy.bytes(manager.freeBytes ?? 0))
    }
}

private struct PackInstrumentRow: View {
    let pack: SoundPack
    let instrument: String
    let full: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).font(.body).foregroundStyle(Color.studioText)
                if let detail { Text(verbatim: detail).font(.caption).foregroundStyle(Color.muted) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            CapsuleLabel(text: full ? "tier.full" : "tier.core")
        }
        .frame(minHeight: StudioMetrics.hitTarget)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("packs.instrument.\(pack.id).\(instrument)")
    }

    private var name: String {
        guard let entry = InstrumentCatalog.entry(instrument) else { return instrument }
        let localized = NSLocalizedString(entry.titleKey, tableName: "Instruments", comment: "")
        return localized != entry.titleKey ? localized : entry.title
    }

    /// "88 notes × 5 layers · release" from the catalog's full version.
    private var detail: String? {
        guard let entry = InstrumentCatalog.entry(instrument), let full = entry.full else { return nil }
        var parts = [String(format: NSLocalizedString("%lld notes × %lld layers", comment: "Sound pack instrument"), Int64(entry.range.count), Int64(full.layers))]
        if full.releaseSamples { parts.append(NSLocalizedString("release", comment: "Sound pack instrument")) }
        return parts.joined(separator: " · ")
    }
}

/// The detail's floating bar: one lime action at rest, glass Stop / Pause / Resume while it
/// downloads, nothing once installed.
private struct PackDetailBar: View {
    let manager: PackManager
    let pack: SoundPack
    let stop: () -> Void

    var body: some View {
        Group {
            switch manager.packState(pack.id) {
            case .available: lime(String(format: NSLocalizedString("Download · %@", comment: "Sound pack"), PackCopy.bytes(pack.downloadBytes)), "packs.download.") { manager.userDownload(pack.id) }
            case .updateAvailable: lime(String(format: NSLocalizedString("Update · %@", comment: "Sound pack"), PackCopy.bytes(pack.downloadBytes)), "packs.update.") { manager.userDownload(pack.id) }
            case .needsStorage: lime(NSLocalizedString("Check again", comment: "Sound pack"), "packs.retry.") { manager.userDownload(pack.id) }
            case .damaged: lime(NSLocalizedString("Repair", comment: "Sound pack"), "packs.repair.") { manager.repair(pack.id) }
            case .failed(.appUpdateRequired, _): EmptyView()
            case .failed: lime(NSLocalizedString("Retry", comment: "Sound pack"), "packs.retry.") { manager.userDownload(pack.id) }
            case .queued, .downloading, .paused, .waitingForNetwork: transferButtons
            default: EmptyView()
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func lime(_ title: String, _ identifier: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(verbatim: title).glassActionLabel(prominent: true) }
            .luzFloatingAction(prominent: true)
            .accessibilityIdentifier(identifier + pack.id)
    }

    private var transferButtons: some View {
        HStack(spacing: LuzGlass.gap) {
            Button(action: stop) { Text("Stop").glassActionLabel(prominent: false) }
                .luzFloatingAction()
                .accessibilityIdentifier("packs.cancel." + pack.id)
            pauseOrResume
        }
    }

    @ViewBuilder private var pauseOrResume: some View {
        switch manager.packState(pack.id) {
        case .downloading where manager.supportsPause:
            Button { manager.pause(pack.id) } label: { Text("Pause").glassActionLabel(prominent: false) }
                .luzFloatingAction()
                .accessibilityIdentifier("packs.pause." + pack.id)
        case .paused(byUser: true):
            Button { manager.resume(pack.id) } label: { Text("Resume").glassActionLabel(prominent: false) }
                .luzFloatingAction()
                .accessibilityIdentifier("packs.resume." + pack.id)
        default:
            EmptyView()
        }
    }
}

// MARK: - Dialogs

/// "Download 700 MB over cellular?" (BUILD59_DESIGN §3.6): Use cellular, Wait for Wi-Fi, Cancel.
private struct PackCellularDialog: ViewModifier {
    let manager: PackManager

    func body(content: Content) -> some View {
        content.confirmationDialog(Text(verbatim: title), isPresented: shown, titleVisibility: .visible, presenting: manager.cellularPrompt) { prompt in
            Button("Use cellular") { manager.useCellular(prompt.packID) }.accessibilityIdentifier("packs.cellular.allow.dialog")
            Button("Wait for Wi-Fi") { manager.waitForWiFi() }.accessibilityIdentifier("packs.cellular.wait")
            Button("Cancel", role: .cancel) { manager.waitForWiFi(); manager.cancel(prompt.packID) }
        } message: { prompt in
            Text(LocalizedStringKey(prompt.lowData ? "Low Data Mode is on." : "There's no Wi-Fi right now."))
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { manager.cellularPrompt != nil }, set: { visible in if !visible { manager.cellularPrompt = nil } })
    }

    private var title: String {
        String(format: NSLocalizedString("Download %@ over cellular?", comment: "Sound packs cellular"), PackCopy.bytes(manager.cellularPrompt?.bytes ?? 0))
    }
}

/// "Not enough space" with the A8 sum (download + install + 500 MB) and the free space now;
/// "Remove other packs" scrolls to the downloaded ones.
private struct PackStorageAlert: ViewModifier {
    let manager: PackManager
    let showDownloaded: () -> Void

    func body(content: Content) -> some View {
        content.alert(Text(verbatim: title), isPresented: shown, presenting: manager.storagePrompt) { _ in
            Button("Remove other packs") { manager.storagePrompt = nil; showDownloaded() }.accessibilityIdentifier("packs.storage.need")
            Button("Cancel", role: .cancel) { manager.storagePrompt = nil }
        } message: { id in
            Text(verbatim: message(id))
        }
    }

    private var shown: Binding<Bool> {
        Binding(get: { manager.storagePrompt != nil }, set: { visible in if !visible { manager.storagePrompt = nil } })
    }

    private var title: String {
        guard let id = manager.storagePrompt, case .needsStorage(let bytes) = manager.packState(id) else { return "" }
        return String(format: NSLocalizedString("Not enough space: free up %@ more", comment: "Sound packs storage"), PackCopy.bytes(bytes))
    }

    private func message(_ id: String) -> String {
        let need = manager.pack(id)?.requiredFreeBytes ?? 0
        return String(format: NSLocalizedString("This pack needs %@ free: the download, the install and 500 MB to spare. %@ is free.", comment: "Sound packs storage"),
                      PackCopy.bytes(need), PackCopy.bytes(manager.freeBytes ?? 0))
    }
}

// MARK: - Copy

/// The designer's state lines (BUILD59_DESIGN §3.4) and actions, shared by rows and the detail.
/// The pure helpers are nonisolated; what reads the manager runs on the main actor.
enum PackCopy {
    static func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }

    static func percent(_ fraction: Double) -> String { "\(Int64((fraction * 100).rounded(.down)))%" }

    @MainActor static func installedSize(_ pack: SoundPack, manager: PackManager) -> Int64 {
        manager.installedSize(of: pack)
    }

    /// The fraction to draw as a bar, while downloading or checking.
    static func progress(_ state: PackState) -> Double? {
        switch state {
        case .downloading(let fraction), .verifying(let fraction): fraction
        default: nil
        }
    }

    static func source(_ source: String, license: String?) -> String {
        guard let license, license != "CC0-1.0" else {
            return String(format: NSLocalizedString("%@ · CC0: use it in your tracks, no credit needed", comment: "Sound pack source"), source)
        }
        return source + " · " + license
    }

    @MainActor static func status(_ pack: SoundPack, manager: PackManager) -> String {
        let state = manager.packState(pack.id)
        switch state {
        case .available: return format("Download %@ · uses %@", bytes(pack.downloadBytes), bytes(pack.installBytes))
        case .waitingForNetwork(.offline): return text("Starts when you're back online")
        case .waitingForNetwork: return format("Waiting for Wi-Fi · %@", bytes(pack.downloadBytes))
        case .needsStorage(let need): return format("Not enough space: free up %@ more", bytes(need))
        case .queued: return text("Queued · next")
        case .downloading(let fraction):
            return String(format: text("Downloading · %lld%% · %@ of %@"), whole(fraction), bytes(Int64(Double(pack.downloadBytes) * fraction)), bytes(pack.downloadBytes))
        case .paused(byUser: true): return String(format: text("Paused · %lld%%"), whole(manager.packFraction(pack.id)))
        case .paused: return text("iOS paused the download · it resumes on its own")
        case .verifying(let fraction): return String(format: text("Checking files · %lld%%"), whole(fraction))
        case .installing(let done, let total): return String(format: text("Getting ready to play · %lld of %lld"), Int64(done), Int64(total))
        case .installed: return format("Downloaded · %@ on iPhone", bytes(installedSize(pack, manager: manager)))
        // 65: an update that fixes how an instrument plays says so (it starts on its own on Wi-Fi).
        case .updateAvailable(let installed, let latest) where InstrumentResolver.fixes(pack, installed: installed, latest: latest):
            return format("Sound fix · download %@ · light versions play until then", bytes(pack.downloadBytes))
        case .updateAvailable: return format("New version · download %@", bytes(pack.downloadBytes))
        case .damaged: return text("Files damaged; light versions play")
        case .failed(let failure, _): return failed(failure, pack: pack, manager: manager)
        case .removing: return text("Removing…")
        }
    }

    @MainActor private static func failed(_ failure: PackFailure, pack: SoundPack, manager: PackManager) -> String {
        switch failure {
        case .network, .timeout:
            guard let delay = manager.retryDelay(pack.id) else { return text("Download failed") }
            return String(format: text("Download stopped · retrying in %lld s"), Int64(delay))
        case .integrity: return text("Files arrived damaged; download again")
        case .unavailable: return text("This pack isn't available right now. Try later.")
        case .appUpdateRequired: return text("Needs a newer La Grilla")
        case .storage, .unknown: return text("Download failed")
        }
    }

    /// The state's 44 pt action (nil: a spinner or the installed check mark).
    @MainActor static func action(for state: PackState, pack: SoundPack, manager: PackManager) -> PackAction? {
        let id = pack.id
        switch state {
        case .available:
            let label = String(format: text("Download the %@ pack, %@"), manager.title(of: pack), bytes(pack.downloadBytes))
            return PackAction(symbol: "arrow.down.circle", identifier: "packs.download." + id, label: label) { manager.userDownload(id) }
        case .waitingForNetwork(.offline), .queued, .paused(byUser: false): return cancel(id, manager: manager, symbol: "xmark.circle")
        case .waitingForNetwork:
            return PackAction(symbol: "antenna.radiowaves.left.and.right", identifier: "packs.cellular.allow", label: text("Use cellular")) { manager.askCellular(id) }
        case .needsStorage:
            return PackAction(symbol: "arrow.clockwise", identifier: "packs.retry." + id, label: text("Check again")) { manager.userDownload(id) }
        case .downloading:
            guard manager.supportsPause else { return cancel(id, manager: manager, symbol: "xmark") }
            return PackAction(symbol: "pause.fill", identifier: "packs.pause." + id, label: text("Pause")) { manager.pause(id) }
        case .paused(byUser: true):
            return PackAction(symbol: "play.fill", identifier: "packs.resume." + id, label: text("Resume")) { manager.resume(id) }
        case .updateAvailable:
            let label = String(format: text("Update · %@"), bytes(pack.downloadBytes))
            return PackAction(symbol: "arrow.triangle.2.circlepath", identifier: "packs.update." + id, label: label) { manager.userDownload(id) }
        case .damaged:
            return PackAction(symbol: "wrench.and.screwdriver", identifier: "packs.repair." + id, label: text("Repair")) { manager.repair(id) }
        case .failed(.appUpdateRequired, _):
            return PackAction(symbol: "arrow.up.forward.app", identifier: "packs.app-update." + id, label: text("Needs a newer La Grilla")) {
                if let store = URL(string: "itms-apps://apps.apple.com/") { UIApplication.shared.open(store) }
            }
        case .failed(let failure, _):
            return PackAction(symbol: "arrow.clockwise", identifier: "packs.retry." + id, label: text("Retry"), tint: failure == .integrity ? .record : .mint) {
                manager.userDownload(id)
            }
        case .verifying, .installing, .installed, .removing: return nil
        }
    }

    @MainActor private static func cancel(_ id: String, manager: PackManager, symbol: String) -> PackAction {
        PackAction(symbol: symbol, identifier: "packs.cancel." + id, label: text("Cancel the download")) { manager.cancel(id) }
    }

    private static func whole(_ fraction: Double) -> Int64 { Int64((min(1, max(0, fraction)) * 100).rounded(.down)) }

    private static func text(_ key: String) -> String { NSLocalizedString(key, comment: "Sound packs") }

    private static func format(_ key: String, _ first: String, _ second: String) -> String { String(format: text(key), first, second) }

    private static func format(_ key: String, _ value: String) -> String { String(format: text(key), value) }
}

// MARK: - 61 · The stems model (group T, design §1.4)

/// "Models": the stems model's row (`packs.row.stems-model`), apart from the sound library's instruments.
struct StemsModelSection: View {
    let open: () -> Void
    @State private var model = StemsModelStore.shared

    var body: some View {
        SwiftUI.Section {
            Button(action: open) {
                HStack(spacing: 12) {
                    LuzArtTile(asset: "pack-stems-model", symbol: "cpu", shape: RoundedRectangle(cornerRadius: 12, style: .continuous), side: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: StemsCopy.text("Stem separation")).font(.headline).foregroundStyle(Color.studioText)
                        Text(verbatim: StemsModelText.status(model)).font(.caption).foregroundStyle(Color.muted).lineLimit(2)
                        if case .downloading(let fraction) = model.state { ProgressView(value: fraction).tint(.mint) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").foregroundStyle(Color.muted).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: StemsCopy.text("Stem separation") + ", " + StemsModelText.status(model)))
            .accessibilityIdentifier("packs.row." + StemsModel.packID)
        } header: {
            Text(verbatim: StemsCopy.text("Models"))
        }
    }
}

/// The stems model's detail (`packs.detail.stems-model`): both sizes, what is inside, where it runs and the honest
/// model card (the training data the authors did not disclose), with download, repair and remove.
struct StemsModelDetailView: View {
    @State private var model = StemsModelStore.shared
    @State private var manager = PackManager.shared
    @State private var confirmRemove = false

    var body: some View {
        List {
            SwiftUI.Section {
                VStack(alignment: .leading, spacing: 8) {
                    if ArtPlate.exists("pack-stems-model") { ArtPlate(asset: "pack-stems-model", height: 120) }
                    Text(verbatim: StemsCopy.text("Stem separation")).font(StudioTypography.title)
                    Text(verbatim: StemsModelText.status(model)).font(.callout).foregroundStyle(Color.muted)
                }
                .padding(.vertical, 4)
            }
            SwiftUI.Section {
                LabeledContent("Download", value: StemsText.bytes(model.downloadBytes))
                LabeledContent("Uses on iPhone", value: StemsText.bytes(model.installBytes))
                LabeledContent("Extra during install", value: String(format: NSLocalizedString("up to %@", comment: "Sound pack size"), StemsText.bytes(model.downloadBytes)))
                LabeledContent("Free now", value: StemsText.bytes(manager.freeBytes ?? 0))
            } header: { Text("Size") }
            SwiftUI.Section {
                Text(verbatim: StemsCopy.text("HTDemucs v4 model · 4 stems: vocals, drums, bass, other")).font(.callout)
            } header: { Text(verbatim: StemsCopy.text("Inside")) }
            SwiftUI.Section {
                Text(verbatim: StemsCopy.text("Only on this iPhone. No audio is sent anywhere.")).font(.callout)
            } header: { Text(verbatim: StemsCopy.text("Where it runs")) }
            SwiftUI.Section {
                Text(verbatim: StemsCopy.text("Demucs (Meta AI), in our own C++ port · MIT. Trained on the open MUSDB18-HQ set and songs its authors didn't disclose."))
                    .font(.callout)
            } header: { Text(verbatim: StemsCopy.text("Source")) }
            actions
        }
        .luzForm()
        .accessibilityIdentifier("packs.detail." + StemsModel.packID)
        .navigationTitle(StemsCopy.text("Separation model"))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(Text(verbatim: StemsCopy.text("Remove the model")), isPresented: $confirmRemove, titleVisibility: .visible) {
            Button(StemsCopy.text("Remove the model"), role: .destructive) { model.remove() }
            Button(StemsCopy.text("Cancel"), role: .cancel) {}
        }
        .task { model.refresh() }
    }

    @ViewBuilder private var actions: some View {
        SwiftUI.Section {
            switch model.state {
            case .ready:
                Button(StemsCopy.text("Remove the model"), role: .destructive) { confirmRemove = true }
                    .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("packs.remove." + StemsModel.packID)
            case .damaged:
                Button(StemsCopy.format("The model files are damaged; I'll download them again (%@).", StemsText.bytes(model.downloadBytes))) { model.remove(); model.download() }
                    .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("packs.repair." + StemsModel.packID)
            case .downloading:
                Button(StemsCopy.text("Stop"), role: .destructive) { model.cancel() }.frame(minHeight: StudioMetrics.hitTarget)
            case .missing, .failed:
                Button(StemsCopy.text("Download")) { model.download() }
                    .frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("packs.download." + StemsModel.packID)
            }
        }
    }
}

/// The model's state in words (the 59 pack states' wording, from the Stems table).
enum StemsModelText {
    @MainActor static func status(_ model: StemsModelStore) -> String {
        switch model.state {
        case .ready: return StemsCopy.text("downloaded") + " · " + StemsText.bytes(model.installBytes)
        case .downloading(let fraction):
            let done = Int64(Double(model.downloadBytes) * fraction)
            return StemsCopy.format("Downloading · %@%% · %@ of %@", String(Int((fraction * 100).rounded())), StemsText.bytes(done), StemsText.bytes(model.downloadBytes))
        case .damaged: return StemsCopy.format("The model files are damaged; I'll download them again (%@).", StemsText.bytes(model.downloadBytes))
        case .failed(.unavailable): return StemsCopy.text("The separation model can't be downloaded yet. The song waits in Recent.")
        case .missing, .failed: return StemsCopy.format("Download %@ · uses %@", StemsText.bytes(model.downloadBytes), StemsText.bytes(model.installBytes))
        }
    }
}
