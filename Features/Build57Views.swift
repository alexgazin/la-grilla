import SwiftUI
import MusicDomain

// MARK: - 1 · Handpan map

/// 57 · A handpan seen from above: the ding in the middle and the tone fields around it,
/// rising in a zig-zag from the bottom. Fields light mint while touched; the current chord's
/// tones get a ring (the root a dot). Every field is at least 44 pt.
struct HandpanMapView: View {
    let notes: [Int]
    let keyRoot: Int
    let minor: Bool
    var highlight: ChordTones.Highlight? = nil
    var interactive = true
    let play: (Int, Bool) -> Void
    @State private var held: Set<Int> = []

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            // Played fields are at least 44 pt; a thumbnail (not played) keeps its fields apart instead.
            let fieldSize = interactive ? max(44, side * 0.2) : side * 0.2
            ZStack {
                Circle().fill(LinearGradient(colors: [Color.raised, Color.panel], startPoint: .top, endPoint: .bottom))
                    .overlay(Circle().strokeBorder(Color.outline.opacity(0.7), lineWidth: 1))
                    .frame(width: side, height: side)
                ForEach(Array(notes.enumerated()), id: \.offset) { index, pitch in
                    field(pitch, index: index, size: index == 0 ? fieldSize * 1.25 : fieldSize)
                        .position(position(index, side: side, center: CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .contain).accessibilityIdentifier("handpan.map")
    }

    /// The ding sits in the centre; tones alternate right and left around the ring, lowest at the bottom.
    private func position(_ index: Int, side: CGFloat, center: CGPoint) -> CGPoint {
        guard index > 0 else { return center }
        let count = max(1, notes.count - 1)
        let order = index - 1
        let step = Double((order + 1) / 2)
        let sign: Double = order % 2 == 0 ? 1 : -1
        let angle = Double.pi / 2 + sign * step * (2 * Double.pi / Double(count + 1))
        let radius = Double(side) * 0.36
        return CGPoint(x: center.x + CGFloat(cos(angle) * radius), y: center.y + CGFloat(sin(angle) * radius))
    }

    private func field(_ pitch: Int, index: Int, size: CGFloat) -> some View {
        let isHeld = held.contains(pitch)
        let inChord = highlight?.contains(pitch) ?? false
        let isRoot = highlight?.isRoot(pitch) ?? false
        let name = MusicalNotation.noteName(pitch, keyRoot: keyRoot, minor: minor)
        return ZStack {
            Ellipse().fill(isHeld ? Color.mint : Color.lifted)
            Ellipse().strokeBorder(inChord ? Color.harmony : Color.outline.opacity(0.6), lineWidth: inChord ? 2.5 : 1)
            if interactive {
                VStack(spacing: 1) {
                    Text(verbatim: name).font(.system(.caption, design: .rounded, weight: .bold))
                    if isRoot { Circle().fill(Color.mint).frame(width: 6, height: 6).accessibilityHidden(true) }
                }.foregroundStyle(isHeld ? Color.ink : Color.studioText)
            }
        }
        .frame(width: size, height: size * (index == 0 ? 1 : 0.86))
        .contentShape(Ellipse())
        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in press(pitch) }.onEnded { _ in release(pitch) })
        .accessibilityElement().accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(LocalizedStringKey(isRoot ? "Chord root" : inChord ? "Chord tone" : ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { press(pitch); release(pitch) }
        .accessibilityIdentifier(index == 0 ? "handpan.ding" : "handpan.tone.\(index)")
    }

    private func press(_ pitch: Int) {
        guard interactive, !held.contains(pitch) else { return }
        held.insert(pitch); Luz.Haptics.selection(); play(pitch, true)
    }
    private func release(_ pitch: Int) {
        guard held.remove(pitch) != nil else { return }
        play(pitch, false)
    }
}

// MARK: - 1 · Scale picker

/// 57 · Put the song in a scale or a handpan tuning. Chord strips, hints, generators and the AI
/// keep to it; the notes already written stay as they are.
struct ScalePickerView: View {
    @Bindable var session: Session
    @State private var root = 2
    @State private var selected: String?

    var body: some View {
        NavigationStack {
            List {
                SwiftUI.Section {
                    ArtPlate(asset: "scale-handpan", height: 120)
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                SwiftUI.Section {
                    Picker("Root", selection: $root) {
                        ForEach(0..<12, id: \.self) { value in Text(verbatim: Chord.roots[value]).tag(value) }
                    }.accessibilityIdentifier("scale.root")
                    noScaleRow
                } footer: { Text("Notes already written stay as they are. Chords, hints, generators and the AI follow the scale.") }
                SwiftUI.Section("Handpan") {
                    ForEach(ScaleCatalog.handpans) { kind in handpanRow(kind) }
                }
                SwiftUI.Section("Scales") {
                    ForEach(ScaleCatalog.all.filter { kind in !kind.isHandpan }) { kind in scaleRow(kind) }
                }
            }
            .luzForm()
            .navigationTitle("Scale or handpan").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { session.sheet = nil }.accessibilityIdentifier("scale.done") } }
            .onAppear { root = session.project.keyRoot }
        }
        .modifier(SheetMessageAlert(session: session))
    }

    private func names(_ kind: ScaleKind) -> String {
        kind.intervals.map { Chord.roots[($0 + root) % 12] }.joined(separator: " ")
    }

    private var noScaleRow: some View {
        let on = session.project.scale == nil
        return Button { choose(nil) } label: {
            row(title: NSLocalizedString("Major or minor key (no scale)", comment: "Scale picker"), detail: session.project.keyName, on: on)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("scale.none")
    }

    private func scaleRow(_ kind: ScaleKind) -> some View {
        let on = session.project.scale?.kind == kind.id && session.project.keyRoot == root
        return Button { choose(kind) } label: {
            row(title: Chord.roots[root] + " " + NSLocalizedString(kind.name, comment: "Scale"), detail: names(kind), on: on)
        }
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("scale.kind.\(kind.id)")
    }

    private func row(title: String, detail: String, on: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                Text(verbatim: detail).font(.caption).foregroundStyle(Color.muted)
            }
            Spacer()
            checkmark(on)
        }.frame(minHeight: StudioMetrics.hitTarget).contentShape(Rectangle())
    }

    /// The chosen row's mark; VoiceOver hears "Selected" from the row instead.
    private func checkmark(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Color.mint : Color.outline).accessibilityHidden(true)
    }

    private func handpanRow(_ kind: ScaleKind) -> some View {
        let ding = 12 * ((kind.dingOctave ?? 3) + 1) + root
        let notes = (kind.layout ?? []).map { offset in ding + offset }
        let minor = kind.pitchSet().isMinor
        let on = session.project.scale?.kind == kind.id && session.project.keyRoot == root
        return Button { choose(kind) } label: {
            HStack(spacing: StudioMetrics.compact) {
                HandpanMapView(notes: notes, keyRoot: root, minor: minor, interactive: false) { _, _ in }
                    .frame(width: 72, height: 72).allowsHitTesting(false).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: Chord.roots[root] + " " + NSLocalizedString(kind.name, comment: "Scale") + " \(notes.count)").font(.subheadline.weight(.semibold)).foregroundStyle(Color.studioText)
                    Text(verbatim: notes.map { pitch in MusicalNotation.noteName(pitch, keyRoot: root, minor: minor) }.joined(separator: " "))
                        .font(.caption.monospaced()).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: StudioMetrics.tight)
                checkmark(on)
            }.contentShape(Rectangle())
        }
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("scale.kind.\(kind.id)")
    }

    private func choose(_ kind: ScaleKind?) {
        Luz.Haptics.selection()
        let value = root
        session.edit { song in try ScaleEditing.setScale(kind, root: kind == nil ? nil : value, in: &song) }
        if let kind { session.showToast(Chord.roots[value] + " " + NSLocalizedString(kind.name, comment: "Scale")) }
    }
}

// MARK: - 8 · Restyle in one tap

/// 57 · The same chords in another style: the beat, bass, texture and calm/dense shape change
/// in every part at once; one Undo. Instant on this iPhone; Claude can suggest a finer version.
struct RestyleView: View {
    @Bindable var session: Session
    @State private var request = AIRequest()
    @State private var genre: BeatPreset.Genre?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: StudioMetrics.standard) {
                    Text("Your chords stay; the beat, bass and texture change in every part.").font(.subheadline).foregroundStyle(Color.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    // Each style is a Make: a tap previews it at once, on this iPhone.
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: StudioMetrics.tight)], spacing: StudioMetrics.tight) {
                        ForEach(BeatPreset.Genre.allCases.reversed()) { item in genreButton(item) }
                    }
                    if genre != nil {
                        AIRunControls(request: request, prefix: "restyle", claudeTitle: "A finer version with Claude", claudeProfile: BackingTask.profile,
                                      claude: { improve() })
                    }
                    AIResultPanel(session: session, request: request, offline: { if let genre { preview(genre) } }, apply: { variant in apply(variant) })
                    AIUndoNote()
                }.padding(StudioMetrics.standard)
            }
            .background(Color.ink)
            .navigationTitle("Restyle").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { session.endHarmonyPreview(); session.sheet = nil }.accessibilityIdentifier("restyle.done") } }
        }
        .aiConsent(request)
        .modifier(SheetMessageAlert(session: session))
        .onDisappear { session.endHarmonyPreview() }
    }

    private func genreButton(_ item: BeatPreset.Genre) -> some View {
        let on = genre == item
        return Button { genre = item; preview(item) } label: {
            VStack(spacing: 6) {
                Image(systemName: item.symbol).font(.title3).accessibilityHidden(true)
                Text(LocalizedStringKey(item.title)).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
            }
            .padding(.horizontal, StudioMetrics.micro)
            .frame(maxWidth: .infinity, minHeight: 72)
            .foregroundStyle(on ? Color.ink : Color.studioText)
            .background(RoundedRectangle(cornerRadius: Luz.Radius.card, style: .continuous).fill(on ? Color.mint : Color.raised))
        }.buttonStyle(.plain).accessibilityIdentifier("restyle.genre.\(item.rawValue)").accessibilityAddTraits(on ? .isSelected : [])
    }

    private func apply(_ variant: AIVariant) -> Bool {
        guard let candidate = variant.candidate, let preview = request.preview else { return false }
        return session.applyAI(candidate, base: preview.baseRevision, toast: NSLocalizedString("New style applied", comment: "Restyle"))
    }

    private var brief: BackingBrief {
        BackingBrief(style: genre?.title ?? "", form: .keep, lockedSections: Set(session.project.sections.map(\.id)), variation: request.variation,
                     styleSummary: StyleMemoryStore.shared.summaryForRequests)
    }

    /// The rules version: the style's beat (closest to the song's tempo), bass and texture in
    /// every part, chords kept.
    private func preview(_ item: BeatPreset.Genre) {
        let snapshot = session.project, brief = brief
        do {
            var input = BackingTask.Input(brief: brief, project: snapshot, language: ClaudeRunner.language)
            input.brief.style = item.title
            guard let outcome = try ClaudeRunner.offline(BackingTask.self, input: input) else { return }
            request.show(model(outcome, title: item.title))
        } catch { session.message = error.localizedDescription }
    }

    private func improve() {
        guard let item = genre else { return }
        let snapshot = session.project
        var brief = brief
        brief.style = item.title
        let input = BackingTask.Input(brief: brief, project: snapshot, language: ClaudeRunner.language)
        request.start {
            let outcome = try await ClaudeRunner.run(BackingTask.self, input: input, settings: ClaudeSettings.load())
            return self.model(outcome, title: item.title)
        }
    }

    private func model(_ outcome: ClaudeOutcome<ClaudeBacking.Result>, title: String) -> AIPreviewModel {
        let rows = outcome.result.output.changes.map { change in
            change.part + ": " + [change.rhythm.isEmpty ? nil : NSLocalizedString(change.rhythm, comment: "Beat"), NSLocalizedString(change.bass.title, comment: "Bass style"),
                                  NSLocalizedString(change.texture.title, comment: "Texture"), NSLocalizedString(change.energy.title, comment: "Energy")].compactMap { $0 }.joined(separator: " · ")
        }
        return AIPreviewModel(title: title, explanation: outcome.result.explanation, costLine: AIPreviewModel.cost(outcome.source, usage: outcome.usage),
                              repairs: outcome.result.repairs, variants: [AIVariant(label: NSLocalizedString(title, comment: "Genre"), candidate: outcome.result.output.project, rows: rows)],
                              baseRevision: outcome.result.baseRevision)
    }
}

// MARK: - 19 · Your style

/// 57 · What the app has learned about the musician's usual choices: visible, editable,
/// clearable, and sent to Claude only when allowed.
struct StyleMemoryView: View {
    @State private var profile = StyleMemoryStore.shared.profile
    @State private var learning = StyleMemoryStore.shared.learning
    @State private var sendToClaude = AIConsent.granted().contains(.styleMemory)

    var body: some View {
        List {
            SwiftUI.Section {
                Toggle("Learn from my songs", isOn: $learning).tint(.mint)
                    .onChange(of: learning) { _, value in UserDefaults.standard.set(value, forKey: StyleMemoryStore.enabledKey) }
                    .accessibilityIdentifier("style.learning")
                Toggle("Use it in AI requests", isOn: $sendToClaude).tint(.mint)
                    .onChange(of: sendToClaude) { _, value in
                        if value { AIConsent.grant(.styleMemory) } else { AIConsent.withdrawScope(.styleMemory) }
                    }.accessibilityIdentifier("style.send")
            } footer: { Text("Kept only on this iPhone. With \"Use it in AI requests\", Claude gets one short line like \"usually 85–95 BPM, handpan ripple, low ostinato\".") }
            if let summary = profile.summary {
                SwiftUI.Section("What Claude would read") { Text(verbatim: summary).font(.footnote).accessibilityIdentifier("style.summary") }
            }
            ForEach(StyleMemoryProfile.Category.allCases, id: \.self) { category in
                let entries = (profile.weights[category] ?? [:]).sorted { $0.value > $1.value }
                if !entries.isEmpty {
                    SwiftUI.Section {
                        ForEach(entries, id: \.key) { entry in
                            HStack {
                                Text(LocalizedStringKey(entry.key)).font(.subheadline)
                                Spacer()
                                Capsule().fill(Color.mint.opacity(0.6)).frame(width: CGFloat(min(80, 16 + entry.value * 20)), height: 6).accessibilityHidden(true)
                            }
                            .swipeActions { Button("Forget", role: .destructive) { StyleMemoryStore.shared.remove(category, entry.key); profile = StyleMemoryStore.shared.profile } }
                        }
                    } header: {
                        // 58: one identifier per category (`style.feel`, `style.texture`…) for UI tests.
                        Text(LocalizedStringKey(category.title)).accessibilityIdentifier("style.\(category.rawValue)")
                    }
                }
            }
            if profile.songs == 0 {
                Text("Nothing yet. Apply a backing or a few edits and your usual choices show up here.").font(.footnote).foregroundStyle(Color.muted)
            } else {
                Button("Forget everything", role: .destructive) { StyleMemoryStore.shared.clear(); profile = StyleMemoryStore.shared.profile }
                    .accessibilityIdentifier("style.clear")
            }
        }
        .luzForm()
        .navigationTitle("Your style")
    }
}

extension AIConsent {
    /// Withdraws one kind of data only.
    static func withdrawScope(_ scope: ClaudeDataScope, _ defaults: UserDefaults = .standard) {
        defaults.set(granted(defaults).subtracting(scope).rawValue, forKey: key)
    }
}

/// 57 · A generated illustration on a graphite plate; decorative, hidden from VoiceOver.
struct ArtPlate: View {
    let asset: String
    var height: CGFloat = 140
    var body: some View {
        Image(asset).resizable().aspectRatio(contentMode: .fill)
            .frame(maxWidth: .infinity).frame(height: height).clipped()
            // The art is drawn on graphite: the plate keeps that graphite in Light too.
            .background(Color(red: 0.055, green: 0.059, blue: 0.071))
            .clipShape(RoundedRectangle(cornerRadius: Luz.Radius.surface, style: .continuous))
            .accessibilityHidden(true)
    }
}
