import SwiftUI
import MusicDomain

/// 76 · A pan the player typed in: ding, tone fields and the underside, remembered between songs.
struct SavedPan: Codable, Equatable, Identifiable {
    var name: String
    var ding: Int
    var fields: [Int]
    var under: [Int]
    var id: String { name + "\(ding)" + fields.map(String.init).joined(separator: ",") }

    private static let key = "pans.mine"
    static func all() -> [SavedPan] {
        guard let data = UserDefaults.standard.data(forKey: key), let pans = try? JSONDecoder().decode([SavedPan].self, from: data) else { return [] }
        return pans
    }
    /// Puts `pan` first (a pan of the same name is replaced); keeps the last eight.
    static func remember(_ pan: SavedPan) {
        var pans = all().filter { $0.name != pan.name }
        pans.insert(pan, at: 0)
        if let data = try? JSONEncoder().encode(Array(pans.prefix(8))) { UserDefaults.standard.set(data, forKey: key) }
    }
    static func forget(_ pan: SavedPan) {
        let pans = all().filter { $0.id != pan.id }
        if let data = try? JSONEncoder().encode(pans) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// 76 · "My pan": the player enters the notes of their own handpan (any layout: a rare scale, extra fields, an
/// underside), sees it at once, and puts the song in it. The scale, chord strip, Claude and the generators follow.
struct PanEditorView: View {
    @Bindable var session: Session
    /// Called after the song took the pan; tells whether the song had a handpan before.
    var saved: (_ hadHandpan: Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var ding = 50
    @State private var fields: [Int] = [57, 58, 60, 62, 64, 65, 67, 69]
    @State private var under: [Int] = []
    @State private var mine = SavedPan.all()

    private var built: Result<PanBuilder.Result, PanBuilder.Failure> {
        do { return .success(try PanBuilder.build(name: name.isEmpty ? NSLocalizedString("My pan", comment: "Scale") : name, ding: ding, fields: fields, under: under)) }
        catch { return .failure(error as? PanBuilder.Failure ?? .range) }
    }

    private var isValid: Bool { if case .success = built { return true } else { return false } }
    private var sortedNotes: [Int] { [ding] + fields.sorted() }
    private func noteName(_ pitch: Int) -> String { MusicalNotation.noteName(pitch, keyRoot: ding % 12, minor: false) }

    var body: some View {
        NavigationStack {
            List {
                SwiftUI.Section {
                    HandpanMapView(notes: sortedNotes, keyRoot: ding % 12, minor: false, interactive: false) { _, _, _ in }
                        .frame(height: 150).frame(maxWidth: .infinity).accessibilityHidden(true)
                    Text(verbatim: zip(HandpanTab.labels(sortedNotes), sortedNotes).map { "\($0) \(noteName($1))" }.joined(separator: "   "))
                        .font(.caption.monospaced()).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("pan.summary")
                    if case .failure(let failure) = built {
                        Label(message(failure), systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Color.orange)
                            .accessibilityIdentifier("pan.problem")
                    }
                }
                SwiftUI.Section {
                    TextField("Name, e.g. My D Kurd", text: $name).textInputAutocapitalization(.words)
                        .accessibilityIdentifier("pan.name")
                    noteStepper(title: NSLocalizedString("Ding", comment: "Handpan"), value: $ding, id: "pan.ding")
                }
                SwiftUI.Section {
                    ForEach(fields.indices, id: \.self) { index in
                        noteStepper(title: String(format: NSLocalizedString("Field %d", comment: "Handpan"), index + 1), value: fieldBinding(index), id: "pan.field.\(index + 1)")
                    }
                    .onDelete { offsets in fields.remove(atOffsets: offsets) }
                    Button { fields.append(min(96, (fields.max() ?? ding) + 2)) } label: { Label("Add a field", systemImage: "plus.circle") }
                        .disabled(fields.count >= 17).frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("pan.field.add")
                } header: { Text("Tone fields") } footer: { Text("Any order; the numbers follow the pitch, lowest first. Up to 17 fields above the ding.") }
                SwiftUI.Section {
                    ForEach(under.indices, id: \.self) { index in
                        noteStepper(title: HandpanTab.undersideLabel(index), value: underBinding(index), id: "pan.under.\(index + 1)")
                    }
                    .onDelete { offsets in under.remove(atOffsets: offsets) }
                    Button { under.append(max(24, (under.min() ?? ding) - 2)) } label: { Label("Add an underside note", systemImage: "plus.circle") }
                        .disabled(under.count >= 8).frame(minHeight: StudioMetrics.hitTarget).accessibilityIdentifier("pan.under.add")
                } header: { Text("Underside") } footer: { Text("Optional. The notes on the bottom of the pan; the Bottom switch in Jam plays them.") }
                if !mine.isEmpty {
                    SwiftUI.Section("My pans") {
                        ForEach(mine) { pan in
                            Button { load(pan) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: pan.name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                                    Text(verbatim: ([pan.ding] + pan.fields).map(noteName).joined(separator: " ")).font(.caption.monospaced()).foregroundStyle(Color.muted)
                                }.frame(minHeight: StudioMetrics.hitTarget, alignment: .leading)
                            }
                            .swipeActions { Button(role: .destructive) { SavedPan.forget(pan); mine = SavedPan.all() } label: { Label("Delete", systemImage: "trash") } }
                        }
                    }
                }
            }
            .navigationTitle(Text("My pan"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.accessibilityIdentifier("pan.cancel") }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use this pan") { use() }.disabled(!isValid).accessibilityIdentifier("pan.use")
                }
            }
        }
        .onAppear(perform: loadCurrent)
        .accessibilityIdentifier("pan.editor")
    }

    private func noteStepper(title: String, value: Binding<Int>, id: String) -> some View {
        Stepper(value: value, in: 24...96) {
            HStack {
                Text(verbatim: title).font(.subheadline)
                Spacer()
                Text(verbatim: noteName(value.wrappedValue)).font(.subheadline.monospaced().weight(.semibold))
            }
        }
        .accessibilityIdentifier(id)
    }

    private func fieldBinding(_ index: Int) -> Binding<Int> {
        Binding(get: { fields.indices.contains(index) ? fields[index] : ding }, set: { if fields.indices.contains(index) { fields[index] = $0 } })
    }
    private func underBinding(_ index: Int) -> Binding<Int> {
        Binding(get: { under.indices.contains(index) ? under[index] : ding }, set: { if under.indices.contains(index) { under[index] = $0 } })
    }

    private func message(_ failure: PanBuilder.Failure) -> String {
        switch failure {
        case .fieldCount: NSLocalizedString("A pan needs 4 to 17 fields besides the ding.", comment: "Pan editor")
        case .belowDing: NSLocalizedString("Every field must be higher than the ding.", comment: "Pan editor")
        case .duplicate: NSLocalizedString("Two fields have the same note.", comment: "Pan editor")
        case .tooManyNotes: NSLocalizedString("More than 8 different notes: the song's scale holds up to 8.", comment: "Pan editor")
        case .tooFewNotes: NSLocalizedString("Fewer than 5 different notes: add fields with other notes.", comment: "Pan editor")
        case .range: NSLocalizedString("The ding or the top field is out of range.", comment: "Pan editor")
        case .underside: NSLocalizedString("Up to 8 underside notes, within two octaves of the ding, none twice.", comment: "Pan editor")
        }
    }

    /// Starts from the song's own pan when it has a custom one, else from a D Kurd.
    private func loadCurrent() {
        guard let scale = session.project.scale, scale.kind == "custom", let pitches = session.project.instrumentPitches else { return }
        name = scale.name ?? ""
        ding = pitches[0]; fields = Array(pitches.dropFirst()); under = session.project.undersidePitches ?? []
    }

    private func load(_ pan: SavedPan) {
        name = pan.name; ding = pan.ding; fields = pan.fields; under = pan.under
        Luz.Haptics.selection()
    }

    private func use() {
        guard case .success(let result) = built else { return }
        let hadHandpan = session.project.instrumentPitches != nil
        SavedPan.remember(SavedPan(name: result.scale.name ?? "", ding: ding, fields: fields.sorted(), under: under.sorted()))
        session.edit { project in try PanBuilder.apply(result, to: &project) }
        session.showToast(Chord.roots[result.keyRoot] + " " + (result.scale.name ?? ""))
        saved(hadHandpan)
        dismiss()
    }
}
