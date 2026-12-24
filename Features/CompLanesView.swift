import SwiftUI
import MusicDomain

// MARK: - 60 · Best take: take lanes and swipe-to-comp (design §1.6; architect A1.5; group A)
//
// A take group (the passes of loop takes, or a punch-in over older material) shows one lane per take
// and the comp on top. A swipe over a take lane puts that stretch in the comp, snapped to phrases or
// beats; a tap takes the whole phrase. Every gesture is one undo. Takes are never deleted by the
// comp: "Delete unused takes" is the one destructive action, and Undo brings them back while the
// song is open. The lanes are instruments, drawn in code on matte panels: no glass, no art.

/// 60 · Comp gestures on a take group (pure: the views run them inside `Session.edit`). Group V's
/// `AudioComp` gestures may take these over at integration; the comp format is the step-0 one.
enum CompEditing {
    /// `comp` with `range` (clamped to the group) playing `take`; the rest keeps its takes, and
    /// neighbouring segments of one take merge.
    static func choose(_ take: UUID?, in range: Range<Int>, comp: [CompSegment], group: TakeGroup) -> [CompSegment] {
        let lower = max(range.lowerBound, group.start), upper = min(range.upperBound, group.start + group.length)
        guard lower < upper else { return comp }
        var result: [CompSegment] = []
        for segment in comp {
            if segment.end <= lower || segment.start >= upper { result.append(segment); continue }
            if segment.start < lower { result.append(CompSegment(start: segment.start, end: lower, take: segment.take)) }
            if segment.end > upper { result.append(CompSegment(start: upper, end: segment.end, take: segment.take)) }
        }
        result.append(CompSegment(start: lower, end: upper, take: take))
        result.sort { $0.start < $1.start }
        var merged: [CompSegment] = []
        for segment in result {
            if let last = merged.last, last.end == segment.start, last.take == segment.take { merged[merged.count - 1].end = segment.end }
            else { merged.append(segment) }
        }
        return merged
    }

    /// The phrases of a group: bars (by phrase, until the take analysis of group H names sung
    /// phrases) or beats (by beat).
    static func phrases(_ group: TakeGroup, byBeat: Bool) -> [Range<Int>] {
        let step = byBeat ? ppq : barTicks, end = group.start + group.length
        return stride(from: group.start, to: end, by: step).map { $0 ..< min(end, $0 + step) }
    }

    /// The take the comp plays at `tick` (nil: silence).
    static func take(at tick: Int, in comp: [CompSegment]) -> UUID? {
        comp.first { $0.start <= tick && tick < $0.end }?.take
    }

    /// Takes of the group neither a comp segment nor the track's double plays.
    static func unused(_ group: TakeGroup, on track: AudioTrack?) -> [TakeRef] { AudioComp.unusedTakes(group, double: track?.double) }

    /// Removes the group's unused takes, and the recordings nothing else plays (clips, other groups,
    /// melodies made from a recording, performance takes). Returns the bytes those recordings held.
    @discardableResult static func purge(group id: UUID, track trackID: UUID, in project: inout Project) -> Int {
        guard let t = project.audioTracks?.firstIndex(where: { $0.id == trackID }),
              let g = project.audioTracks![t].takeGroups?.firstIndex(where: { $0.id == id }) else { return 0 }
        let dropped = Set(unused(project.audioTracks![t].takeGroups![g], on: project.audioTracks![t]).map(\.id))
        project.audioTracks![t].takeGroups![g].takes.removeAll { dropped.contains($0.id) }
        var used = Set<UUID>()
        for track in project.audioTracks ?? [] {
            used.formUnion(track.clips.map(\.assetID))
            for group in track.takeGroups ?? [] { used.formUnion(group.takes.map(\.assetID)) }
        }
        for track in project.tracks { for clip in track.clips { if let source = clip.sourceAssetID { used.insert(source) } } }
        for take in project.performanceTakes ?? [] { used.formUnion((take.source.audioAssets ?? []).map(\.id)) }
        let freed = (project.audioAssets ?? []).filter { !used.contains($0.id) }.reduce(0) { $0 + $1.byteCount }
        project.audioAssets = project.audioAssets?.filter { used.contains($0.id) }
        if project.audioAssets?.isEmpty == true { project.audioAssets = nil }
        return freed
    }

    /// "Suggest the steadiest phrases" (a rule on this iPhone, no AI): per phrase, the take whose level
    /// is steadiest (lowest spread of its 50 ms levels), skipping near-silent and clipped stretches.
    static func steadiest(_ group: TakeGroup, phrases: [Range<Int>], levels: [UUID: [Float]], bpm: Double) -> [(Range<Int>, UUID)] {
        var choices: [(Range<Int>, UUID)] = []
        for phrase in phrases {
            var best: (UUID, Double)?
            for take in group.takes where take.muted != true {
                guard let all = levels[take.id] else { continue }
                let from = Int(AudioTrackEditing.seconds(ticks: phrase.lowerBound - group.start, bpm: bpm) / 0.05)
                let to = Int(AudioTrackEditing.seconds(ticks: phrase.upperBound - group.start, bpm: bpm) / 0.05)
                let slice = all.indices.contains(from) ? Array(all[from..<min(all.count, max(from + 1, to))]) : []
                let voiced = slice.filter { $0 > 0.01 }
                guard voiced.count >= max(2, slice.count / 4), (slice.max() ?? 0) < 0.98 else { continue }
                let mean = voiced.reduce(0, +) / Float(voiced.count)
                let spread = (voiced.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(voiced.count)).squareRoot() / max(mean, 1e-4)
                if best == nil || Double(spread) < best!.1 { best = (take.id, Double(spread)) }
            }
            if let best { choices.append((phrase, best.0)) }
        }
        return choices
    }
}

/// 60 · "Best take" for one track: its take groups (chips when there are several), the comp and the take lanes.
struct CompLanesView: View {
    @Bindable var session: Session
    let trackID: UUID
    @State var groupID: UUID?
    @State private var byBeat = false
    @State private var playSelected = false
    @State private var selectedTake: UUID?
    @State private var playing = false
    @State private var confirmPurge = false
    @State private var levels: [UUID: [Float]] = [:]

    private var lane: Int { session.project.audioTracks?.firstIndex { $0.id == trackID } ?? 0 }
    private var track: AudioTrack? { session.project.audioTracks?.first { $0.id == trackID } }
    private var groups: [TakeGroup] { track?.takeGroups ?? [] }
    private var group: TakeGroup? { groups.first { $0.id == groupID } ?? groups.first { item in item.comp.contains { $0.take != nil } } ?? groups.first }

    var body: some View {
        List {
            if let group {
                if groups.count > 1 { groupPicker(group) }
                headerSection(group)
                lanesSection(group)
                actionsSection(group)
            } else {
                LuzEmptyState(symbol: "square.stack.3d.up", title: VocalCopy.key("No takes on this track yet"), art: "vocal-takes")
            }
        }
        .navigationTitle(VocalCopy.text("Best take"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44) }
                    .accessibilityLabel("Undo").disabled(!session.history.canUndo).accessibilityIdentifier("audio.undo")
            }
        }
        .task(id: group?.takes.map(\.id)) { await loadLevels() }
        .onDisappear { if playing { session.endHarmonyPreview(); playing = false } }
    }

    private func groupPicker(_ current: TakeGroup) -> some View {
        SwiftUI.Section {
            Picker(VocalCopy.text("Best take"), selection: Binding(get: { current.id }, set: { value in groupID = value })) {
                ForEach(groups) { item in Text(verbatim: rangeTitle(item)).tag(item.id) }
            }
            .pickerStyle(.menu)
        }
        .listRowBackground(Color.panel)
    }

    private func rangeTitle(_ group: TakeGroup) -> String {
        let first = group.start / barTicks + 1, last = max(first, (group.start + group.length - 1) / barTicks + 1)
        return VocalCopy.format("Bars %@–%@ · %@", "\(first)", "\(last)", VocalCopy.count("%lld takes", group.takes.count))
    }

    private func headerSection(_ group: TakeGroup) -> some View {
        SwiftUI.Section {
            HStack {
                Text(verbatim: rangeTitle(group)).font(.headline)
                Spacer()
                Button { togglePlay(group) } label: {
                    Image(systemName: playing ? "stop.fill" : "play.fill").frame(width: 44, height: 44)
                }
                .buttonStyle(StudioQuietButtonStyle())
                .accessibilityLabel(Text(VocalCopy.text(playSelected ? "Selected take" : "Comp")))
                .accessibilityValue(Text(LocalizedStringKey(playing ? "playing" : "Off")))
                .accessibilityIdentifier("audio.comp.play")
            }
            StudioSegments(title: VocalCopy.key("Best take"), selection: $playSelected,
                           options: [(false, VocalCopy.key("Comp")), (true, VocalCopy.key("Selected take"))], identifier: "audio.comp.source")
            StudioSegments(title: VocalCopy.key("By phrase"), selection: $byBeat,
                           options: [(false, VocalCopy.key("By phrase")), (true, VocalCopy.key("By beat"))], identifier: "audio.comp.snap")
        }
        .listRowBackground(Color.panel)
    }

    private func lanesSection(_ group: TakeGroup) -> some View {
        SwiftUI.Section {
            TakeLanes(group: group, phrases: CompEditing.phrases(group, byBeat: byBeat), levels: levels, bpm: session.project.bpm, selected: selectedTake,
                      choose: { take, range in choose(take, range, group) }, cycle: { phrase, step in cycle(phrase, step, group) })
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        } footer: {
            Text(VocalCopy.format("Seams are crossfaded over %@. Takes aren't deleted: the comp is a choice you can change.", VocalCopy.milliseconds(group.crossfadeMs ?? TakeGroup.defaultCrossfadeMs)))
                .font(.caption)
        }
        .listRowBackground(Color.panel)
    }

    private func actionsSection(_ group: TakeGroup) -> some View {
        let unused = CompEditing.unused(group, on: track)
        let bytes = unusedBytes(unused)
        return SwiftUI.Section {
            Button { suggest(group) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(VocalCopy.text("Suggest the steadiest phrases"))
                    Text(VocalCopy.text("On this iPhone · free")).font(.caption).foregroundStyle(Color.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .disabled(levels.isEmpty)
            .accessibilityIdentifier("audio.comp.suggest")
            if !unused.isEmpty {
                Button(role: .destructive) { confirmPurge = true } label: {
                    Text(VocalCopy.format("Delete unused takes · frees %@", VocalCopy.bytes(Int64(bytes)))).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityIdentifier("audio.comp.purge")
                .confirmationDialog(VocalCopy.format("Delete the %@ takes the comp doesn't use?", "\(unused.count)"), isPresented: $confirmPurge, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) { session.edit { p in CompEditing.purge(group: group.id, track: trackID, in: &p) } }
                        .accessibilityIdentifier("audio.comp.purge.confirm")
                    Button("Cancel", role: .cancel) {}
                }
            }
        }
        .listRowBackground(Color.panel)
    }

    /// Bytes of the recordings only these takes use.
    private func unusedBytes(_ unused: [TakeRef]) -> Int {
        let ids = Set(unused.map(\.assetID))
        let elsewhere = Set((track?.clips ?? []).map(\.assetID) + groups.flatMap { item in item.takes.filter { take in !unused.contains(take) }.map(\.assetID) })
        return (session.project.audioAssets ?? []).filter { ids.contains($0.id) && !elsewhere.contains($0.id) }.reduce(0) { $0 + $1.byteCount }
    }

    // MARK: Gestures

    private func choose(_ take: UUID, _ range: Range<Int>, _ group: TakeGroup) {
        selectedTake = take
        session.edit { p in
            guard let t = p.audioTracks?.firstIndex(where: { item in item.id == trackID }),
                  let g = p.audioTracks![t].takeGroups?.firstIndex(where: { item in item.id == group.id }) else { return }
            let current = p.audioTracks![t].takeGroups![g]
            p.audioTracks![t].takeGroups![g].comp = CompEditing.choose(take, in: range, comp: current.comp, group: current)
            AudioComp.hush(&p.audioTracks![t], except: group.id, over: range)
        }
    }

    /// VoiceOver: swiping up or down on a phrase plays the next or previous take there.
    private func cycle(_ phrase: Range<Int>, _ step: Int, _ group: TakeGroup) {
        let takes = group.takes.sorted { $0.number < $1.number }
        guard !takes.isEmpty else { return }
        let current = CompEditing.take(at: phrase.lowerBound, in: group.comp).flatMap { id in takes.firstIndex { take in take.id == id } } ?? -1
        let next = takes[(current + step + takes.count) % takes.count]
        choose(next.id, phrase, group)
    }

    private func suggest(_ group: TakeGroup) {
        let choices = CompEditing.steadiest(group, phrases: CompEditing.phrases(group, byBeat: false), levels: levels, bpm: session.project.bpm)
        guard !choices.isEmpty else { return }
        session.edit { p in
            guard let t = p.audioTracks?.firstIndex(where: { item in item.id == trackID }),
                  let g = p.audioTracks![t].takeGroups?.firstIndex(where: { item in item.id == group.id }) else { return }
            var current = p.audioTracks![t].takeGroups![g]
            for (phrase, take) in choices { current.comp = CompEditing.choose(take, in: phrase, comp: current.comp, group: current) }
            p.audioTracks![t].takeGroups![g] = current
            for (phrase, _) in choices { AudioComp.hush(&p.audioTracks![t], except: group.id, over: phrase) }
        }
    }

    private func togglePlay(_ group: TakeGroup) {
        if playing { session.endHarmonyPreview(); playing = false; return }
        var candidate = session.project
        guard let t = candidate.audioTracks?.firstIndex(where: { $0.id == trackID }) else { return }
        for index in candidate.audioTracks!.indices { candidate.audioTracks![index].solo = index == t }
        if playSelected, let take = selectedTake ?? group.takes.last?.id,
           let g = candidate.audioTracks![t].takeGroups?.firstIndex(where: { $0.id == group.id }) {
            candidate.audioTracks![t].takeGroups![g].comp = [CompSegment(start: group.start, end: group.start + group.length, take: take)]
            AudioComp.hush(&candidate.audioTracks![t], except: group.id, over: group.range)
        }
        playing = session.holdPreview(candidate, range: group.start ..< min(candidate.length, group.start + group.length), samples: session.audio.samples)
    }

    /// The 50 ms levels of every take over the group's range (files streamed, never read whole).
    private func loadLevels() async {
        guard let group else { return }
        let bpm = session.project.bpm
        let seconds = AudioTrackEditing.seconds(ticks: group.length, bpm: bpm)
        let urls = session.audio.takeFiles.urls, memory = session.audio.takes
        var result: [UUID: [Float]] = [:]
        for take in group.takes {
            let range = take.offset ..< take.offset + seconds
            if let url = urls[take.assetID] {
                result[take.id] = await Task.detached(priority: .utility) { TakeStore.levels(url, seconds: range) }.value
            } else if let samples = memory.takes[take.assetID] {
                result[take.id] = Self.levels(samples.samples, rate: samples.rate, seconds: range)
            }
            // 84: a pass that began after the group has its quiet bars at the left of its lane, not its first note.
            if take.offset < 0, let heard = result[take.id] { result[take.id] = [Float](repeating: 0, count: Int(-take.offset / 0.05)) + heard }
        }
        levels = result
    }

    nonisolated static func levels(_ samples: [Float], rate: Double, seconds: Range<Double>) -> [Float] {
        let block = max(1, Int(rate * 0.05))
        var result: [Float] = []
        var start = max(0, Int(seconds.lowerBound * rate))
        let end = min(samples.count, Int(seconds.upperBound * rate))
        while start < end {
            let stop = min(end, start + block)
            var sum: Float = 0
            for index in start..<stop { sum += samples[index] * samples[index] }
            result.append((sum / Float(stop - start)).squareRoot())
            start = stop
        }
        return result
    }
}

/// 60 · `TakeLanes`: the comp lane (56 pt) above one lane per take (48 pt), a 64 pt label column and
/// a bar ruler. The comp's phrases are adjustable VoiceOver elements (`audio.comp.phrase.N`).
struct TakeLanes: View {
    let group: TakeGroup
    let phrases: [Range<Int>]
    let levels: [UUID: [Float]]
    let bpm: Double
    let selected: UUID?
    let choose: (UUID, Range<Int>) -> Void
    let cycle: (Range<Int>, Int) -> Void
    private let label: CGFloat = 64

    private var takes: [TakeRef] { group.takes.sorted { $0.number < $1.number } }

    var body: some View {
        GeometryReader { geometry in
            let width = max(120, geometry.size.width - label)
            VStack(alignment: .leading, spacing: 6) {
                ruler(width: width)
                compRow(width: width)
                ForEach(takes) { take in takeRow(take, width: width) }
            }
        }
        .frame(height: 20 + 56 + CGFloat(takes.count) * 54 + 12)
    }

    private func x(_ tick: Int, _ width: CGFloat) -> CGFloat { CGFloat(tick - group.start) / CGFloat(max(1, group.length)) * width }

    private func ruler(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: label)
            Canvas { context, size in
                for bar in stride(from: group.start, to: group.start + group.length, by: barTicks) {
                    let position = x(bar, width)
                    context.draw(Text(verbatim: "\(bar / barTicks + 1)").font(.caption2.monospacedDigit()).foregroundStyle(Color.muted), at: CGPoint(x: position + 8, y: size.height / 2))
                    context.fill(Path(CGRect(x: position, y: 4, width: 1, height: size.height - 8)), with: .color(Color.outline))
                }
            }
            .frame(width: width, height: 20)
        }
        .accessibilityHidden(true)
    }

    private func compRow(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text(VocalCopy.text("Comp")).font(.caption.weight(.semibold)).foregroundStyle(Color.studioText).frame(width: label, alignment: .leading)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in drawComp(context, size: size, width: width) }.accessibilityHidden(true)
                // The phrases tile the lane from the group's start, so VoiceOver frames follow the drawing.
                HStack(spacing: 0) {
                    ForEach(Array(phrases.enumerated()), id: \.offset) { index, phrase in phraseElement(index, phrase, width: width) }
                }
            }
            .frame(width: width, height: 56)
            .background(Color.ink, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("audio.comp.lane")
        }
    }

    private func drawComp(_ context: GraphicsContext, size: CGSize, width: CGFloat) {
        for segment in group.comp {
            guard let id = segment.take, let take = group.takes.first(where: { $0.id == id }) else { continue }
            let rect = CGRect(x: x(segment.start, width), y: 0, width: x(segment.end, width) - x(segment.start, width), height: size.height)
            drawWave(context, levels: levels[id] ?? [], from: segment.start, to: segment.end, in: rect, opacity: 1)
            context.draw(Text(verbatim: "\(take.number)").font(.caption2.monospaced()).foregroundStyle(Color.studioText), at: CGPoint(x: rect.minX + 8, y: 9))
            context.fill(Path(CGRect(x: rect.minX, y: 0, width: 1, height: 10)), with: .color(Color.studioText.opacity(0.7)))
        }
    }

    /// The waveform of `levels` (50 ms blocks from the group's start) between two ticks.
    private func drawWave(_ context: GraphicsContext, levels: [Float], from: Int, to: Int, in rect: CGRect, opacity: Double) {
        guard !levels.isEmpty, rect.width > 1 else { return }
        let first = AudioTrackEditing.seconds(ticks: from - group.start, bpm: bpm) / 0.05
        let last = AudioTrackEditing.seconds(ticks: to - group.start, bpm: bpm) / 0.05
        let columns = max(1, Int(rect.width / 2))
        var path = Path()
        for column in 0..<columns {
            let index = Int(first + (last - first) * Double(column) / Double(columns))
            guard levels.indices.contains(index) else { continue }
            let height = min(1, CGFloat(levels[index]) * 3) * (rect.height - 6)
            path.addRect(CGRect(x: rect.minX + CGFloat(column) * 2, y: rect.midY - height / 2, width: 1.2, height: max(1, height)))
        }
        context.fill(path, with: .color(Color.studioText.opacity(0.6 * opacity)))
    }

    private func phraseElement(_ index: Int, _ phrase: Range<Int>, width: CGFloat) -> some View {
        let takes = self.takes
        let playing = CompEditing.take(at: phrase.lowerBound, in: group.comp)
        let position = takes.firstIndex { $0.id == playing }.map { $0 + 1 } ?? 0
        let first = phrase.lowerBound / barTicks + 1, last = max(first, (phrase.upperBound - 1) / barTicks + 1)
        return Rectangle().fill(Color.studioText.opacity(0.001))
            .frame(width: max(1, x(phrase.upperBound, width) - x(phrase.lowerBound, width)), height: 56)
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(Text(VocalCopy.format("Phrase %@, bars %@–%@", "\(index + 1)", "\(first)", "\(last)")))
            .accessibilityValue(Text(VocalCopy.format("take %@ of %@", "\(position)", "\(takes.count)")))
            .accessibilityAdjustableAction { direction in cycle(phrase, direction == .increment ? 1 : -1) }
            .accessibilityIdentifier("audio.comp.phrase.\(index)")
    }

    private func takeRow(_ take: TakeRef, width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text(VocalCopy.format("Take %@", "\(take.number)")).font(.caption).foregroundStyle(take.id == selected ? Color.mint : Color.muted)
                .frame(width: label, alignment: .leading)
            Canvas { context, size in drawTake(context, take: take, size: size, width: width) }
                .frame(width: width, height: 48)
                .background(Color.ink, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { point in pick(take, from: point.x, to: point.x, width: width) }
                .highPriorityGesture(DragGesture(minimumDistance: 12).onEnded { drag in
                    guard abs(drag.translation.width) >= abs(drag.translation.height) else { return }
                    pick(take, from: drag.startLocation.x, to: drag.location.x, width: width)
                })
                .accessibilityElement()
                .accessibilityLabel(Text(VocalCopy.format("Take %@", "\(take.number)")))
                .accessibilityActions {
                    ForEach(Array(phrases.enumerated()), id: \.offset) { index, phrase in
                        Button(VocalCopy.format("Use phrase %@ from here", "\(index + 1)")) { choose(take.id, phrase) }
                    }
                }
                .accessibilityIdentifier("audio.comp.take.\(take.number)")
        }
    }

    private func drawTake(_ context: GraphicsContext, take: TakeRef, size: CGSize, width: CGFloat) {
        for segment in group.comp where segment.take == take.id {
            let rect = CGRect(x: x(segment.start, width), y: 1, width: x(segment.end, width) - x(segment.start, width), height: size.height - 2)
            let shape = Path(roundedRect: rect, cornerRadius: 6)
            context.fill(shape, with: .color(Color.mint.opacity(0.22)))
            context.stroke(shape, with: .color(Color.mint), lineWidth: 1.5)
        }
        for phrase in phrases.dropFirst() {
            var line = Path(); let position = x(phrase.lowerBound, width)
            line.move(to: CGPoint(x: position, y: 0)); line.addLine(to: CGPoint(x: position, y: size.height))
            context.stroke(line, with: .color(Color.studioText.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
        drawWave(context, levels: levels[take.id] ?? [], from: group.start, to: group.start + group.length, in: CGRect(origin: .zero, size: size), opacity: 1)
    }

    /// A tap takes the phrase under it; a swipe takes every phrase it crosses.
    private func pick(_ take: TakeRef, from start: CGFloat, to end: CGFloat, width: CGFloat) {
        func tick(_ position: CGFloat) -> Int { group.start + Int(Double(max(0, min(width, position)) / width) * Double(group.length)) }
        let low = tick(min(start, end)), high = tick(max(start, end))
        let touched = phrases.filter { $0.upperBound > low && $0.lowerBound <= high }
        guard let first = touched.first, let last = touched.last else { return }
        choose(take.id, first.lowerBound ..< last.upperBound)
    }
}
