import SwiftUI
import MusicDomain

/// 57 · Syllables per line against what the part holds, with the rhyme letters (always on this iPhone).
struct LyricsFitPanel: View {
    let text: String
    /// Syllables the whole part holds (melody notes, or bars × 6).
    let total: Int?

    var body: some View {
        let lines = SyllableFit.lines(text, total: total)
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines) { line in row(line) }
            }
        }
    }

    private func row(_ line: SyllableFit.Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: line.rhyme).font(.caption.monospaced().weight(.bold)).foregroundStyle(Color.mint).frame(width: 18, alignment: .leading)
            Text(verbatim: Syllables.line(line.text).joined(separator: " ")).font(.caption.monospaced()).foregroundStyle(Color.muted).lineLimit(2)
            Spacer(minLength: 4)
            badge(line)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("lyrics.fit.\(line.id)")
    }

    private func badge(_ line: SyllableFit.Line) -> some View {
        let label: String
        if let target = line.target {
            let difference = line.syllables - target
            label = "\(line.syllables)/\(target)" + (difference == 0 ? " ✓" : difference > 0 ? " +\(difference)" : " −\(-difference)")
        } else { label = "\(line.syllables)" }
        let off = abs(line.difference ?? 0)
        return Text(verbatim: label).font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(off == 0 ? Color.mint : off == 1 ? Color.studioText : Color.drums)
            .accessibilityLabel(Text(verbatim: String(format: NSLocalizedString("%d syllables", comment: "Lyrics fit"), line.syllables)))
    }
}

/// 57 · Rhymes for a line of the current stanza: the bundled endings dictionary on this iPhone,
/// and more words and whole lines from Claude (only the stanza is sent). Every suggestion is
/// recounted here. Nothing is saved until the words are saved in the Lyrics sheet.
struct RhymeHelperView: View {
    @Bindable var session: Session
    @Binding var text: String
    /// Syllables the part holds (for the per-line target).
    let total: Int?
    var close: () -> Void
    @State private var stanza = 0
    @State private var line: Int?
    @State private var word = ""
    @State private var request = AIRequest()
    @State private var result: RhymeResult?
    @State private var repairs: [String] = []
    @State private var cost = ""

    private var rawLines: [String] { text.components(separatedBy: "\n") }
    private var stanzas: [[Int]] {
        var groups: [[Int]] = [[]]
        for (index, raw) in rawLines.enumerated() {
            if raw.trimmingCharacters(in: .whitespaces).isEmpty { if !(groups.last?.isEmpty ?? true) { groups.append([]) } } else { groups[groups.count - 1].append(index) }
        }
        return groups.filter { !$0.isEmpty }
    }
    private var current: [Int] { stanzas.indices.contains(stanza) ? stanzas[stanza] : [] }
    /// Syllables a line should have.
    private var perLine: Int? {
        let count = rawLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        guard let total, count > 0 else { return nil }
        return max(1, Int((Double(total) / Double(count)).rounded()))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if stanzas.count > 1 { stanzaPicker }
                    if current.isEmpty { Text("Write a few lines first.").font(.callout).foregroundStyle(Color.muted) }
                    lineList
                    wordField
                    localRhymes
                    claudeSection
                }.padding(18)
            }
            .background(Color.ink)
            .navigationTitle("Rhymes").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { request.cancel(); close() }.accessibilityIdentifier("rhyme.done") } }
        }
        .tint(.mint)
        .modifier(SheetMessageAlert(session: session))
        .aiConsent(request)
        .onAppear { if line == nil { pickDefault() } }
        // Swiping the sheet down skips Done.
        .onDisappear { request.cancel() }
    }

    private var stanzaPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(stanzas.indices, id: \.self) { index in
                    WordsChip(verbatim: String(format: NSLocalizedString("Stanza %d", comment: "Rhymes"), index + 1), selected: index == stanza, identifier: "rhyme.stanza.\(index)") {
                        stanza = index; result = nil; pickDefault()
                    }
                }
            }
        }
    }

    private var lineList: some View {
        let letters = RhymeCheck.scheme(current.map { rawLines[$0] })
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(current.enumerated()), id: \.element) { position, index in
                lineRow(index: index, position: position, letter: letters[position])
            }
        }
    }

    private func lineRow(index: Int, position: Int, letter: String) -> some View {
        let raw = rawLines[index], selected = line == index
        let syllables = Syllables.count(raw)
        let fit = perLine.map { "\(syllables)/\($0)" } ?? "\(syllables)"
        return Button { select(index) } label: {
            HStack(spacing: 8) {
                Text(verbatim: letter).font(.caption.monospaced().weight(.bold)).foregroundStyle(Color.mint).frame(width: 18)
                Text(verbatim: raw).font(.footnote).foregroundStyle(Color.studioText).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Text(verbatim: fit).font(.caption.monospacedDigit()).foregroundStyle(abs(syllables - (perLine ?? syllables)) > 1 ? Color.drums : Color.muted)
            }
            .padding(.horizontal, 10).frame(minHeight: 44)
            .background(selected ? Color.mint.opacity(0.16) : Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
        }
        .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : []).accessibilityIdentifier("rhyme.line.\(position)")
    }

    private var wordField: some View {
        VStack(alignment: .leading, spacing: 6) {
            SmallHeading(text: "Rhyme with")
            TextField("a word", text: $word).textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(10).frame(minHeight: 44).background(Color.raised, in: RoundedRectangle(cornerRadius: Luz.Radius.cell, style: .continuous))
                .onChange(of: word) { _, _ in result = nil }
                .accessibilityIdentifier("rhyme.word")
        }
    }

    @ViewBuilder private var localRhymes: some View {
        let words = RhymeCheck.offlineRhymes(for: word)
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: String(format: NSLocalizedString("Rhymes for “%@”", comment: "Rhymes"), word)).font(.footnote.weight(.semibold))
            if words.isEmpty {
                Text("No rhymes for this word on this iPhone.").font(.caption).foregroundStyle(Color.muted).accessibilityIdentifier("rhyme.none")
            } else {
                rhymeChips(words, prefix: "rhyme.word")
            }
        }
    }

    private func rhymeChips(_ words: [String], prefix: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(words.enumerated()), id: \.offset) { index, candidate in
                    WordsChip(verbatim: candidate, identifier: "\(prefix).\(index)") { use(word: candidate) }
                }
            }
        }
    }

    @ViewBuilder private var claudeSection: some View {
        if request.phase == .idle || request.phase == .ready {
            Button { askClaude() } label: { Label("More with Claude", systemImage: "sparkles").frame(maxWidth: .infinity, minHeight: 44) }
                .buttonStyle(StudioActionStyle(color: .mint, prominent: false)).disabled(word.isEmpty || current.isEmpty)
                .accessibilityIdentifier("rhyme.claude")
            Text("Claude gets only this stanza and the word.").font(.caption).foregroundStyle(Color.muted)
        }
        WordsStatusCard(request: request, offline: nil)
        if let result, request.phase == .ready { claudeResult(result) }
    }

    private func claudeResult(_ result: RhymeResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !result.words.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(result.words.enumerated()), id: \.offset) { index, item in
                            WordsChip(verbatim: item.matches ? item.word : item.word + " ≈", identifier: "rhyme.claude.word.\(index)") { use(word: item.word) }
                        }
                    }
                }
            }
            ForEach(Array(result.lines.enumerated()), id: \.offset) { index, suggestion in suggestionRow(suggestion, index: index) }
            WordsRepairs(repairs: repairs)
            WordsCostLine(text: cost)
        }.padding(12).modifier(StudioSurface())
    }

    private func suggestionRow(_ suggestion: RhymeResult.Line, index: Int) -> some View {
        let target = suggestion.target.map { "\(suggestion.syllables)/\($0)" } ?? "\(suggestion.syllables)"
        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: suggestion.text).font(.footnote)
                Text(verbatim: [target + (suggestion.fits ? " ✓" : ""), suggestion.note].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(suggestion.fits ? Color.muted : Color.drums)
            }
            Spacer(minLength: 4)
            Button("Use") { use(line: suggestion.text) }.font(.footnote.weight(.semibold)).frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("rhyme.use.\(index)")
        }.accessibilityIdentifier("rhyme.suggestion.\(index)")
    }

    // MARK: Actions

    private func pickDefault() {
        guard let first = current.first else { line = nil; word = ""; return }
        select(current.count > 1 ? current[1] : first)
    }

    /// The selected line is the one to change; the word comes from the line before it.
    private func select(_ index: Int) {
        line = index
        guard let position = current.firstIndex(of: index) else { return }
        let partner = position > 0 ? current[position - 1] : index
        word = RhymeCheck.lastWord(rawLines[partner])
        result = nil
    }

    private func use(word replacement: String) {
        guard let line, rawLines.indices.contains(line) else { return }
        var lines = rawLines
        lines[line] = Self.replacingLastWord(lines[line], with: replacement)
        text = lines.joined(separator: "\n")
        Luz.Haptics.selection()
    }

    private func use(line replacement: String) {
        guard let line, rawLines.indices.contains(line) else { return }
        var lines = rawLines
        lines[line] = replacement
        text = lines.joined(separator: "\n")
        Luz.Haptics.selection()
    }

    static func replacingLastWord(_ line: String, with word: String) -> String {
        let chars = Array(line)
        var end = chars.count
        while end > 0, !(chars[end - 1].isLetter || chars[end - 1].isNumber) { end -= 1 }
        guard end > 0 else { return line.isEmpty ? word : line + " " + word }
        var start = end
        while start > 0, chars[start - 1].isLetter || chars[start - 1].isNumber || chars[start - 1] == "-" || chars[start - 1] == "'" { start -= 1 }
        return String(chars[..<start]) + word + String(chars[end...])
    }

    private func askClaude() {
        guard let line, let position = current.firstIndex(of: line) else { return }
        let input = RhymeTask.Input(stanza: current.map { rawLines[$0] }, line: position, word: word, target: perLine, language: ClaudeRunner.language)
        let ask = request
        ask.variation = 0
        request.start {
            var asked = input
            asked.variation = ask.variation
            let outcome = try await ClaudeRunner.run(RhymeTask.self, input: asked, settings: ClaudeSettings.load())
            result = outcome.result.output
            repairs = outcome.result.repairs
            cost = AIPreviewModel.cost(outcome.source, usage: outcome.usage)
            return AIPreviewModel(title: "", explanation: "", costLine: cost, repairs: repairs, variants: [], baseRevision: 0)
        }
    }
}
