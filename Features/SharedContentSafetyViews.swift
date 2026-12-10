import SwiftUI
import MusicDomain

/// 66 · `Safety.strings` (group G): reporting and blocking where the app shows what other people made.
enum SafetyCopy {
    static func text(_ key: String) -> String { NSLocalizedString(key, tableName: "Safety", comment: "") }
    static func format(_ key: String, _ arguments: CVarArg...) -> String { String(format: text(key), locale: Locale.current, arguments: arguments) }
    static func key(_ key: String) -> LocalizedStringKey { LocalizedStringKey(text(key)) }
}

/// What a report sheet is about, and how to block its person if the reporter asks to.
struct ReportTarget: Identifiable {
    let id = UUID()
    let subject: ContentReport.Subject
    /// The name to block with the report ("Also block Ana"); nil when there is no person (a Claude answer).
    var person: String? = nil
    /// Blocks `person`. Room participants are also removed, so the room passes its own action.
    var block: (() -> Void)? = nil
}

/// 66 · Guideline 1.2 · Report (design: a plain form sheet). Send opens the published support page with the report
/// filled in. It never carries recordings, the project file or the remix link: only what the reporter saw and wrote.
struct ContentReportSheet: View {
    @Bindable var session: Session
    let target: ReportTarget
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var reason = ContentReport.Reason.offensive
    @State private var note = ""
    @State private var alsoBlock = false

    var body: some View {
        NavigationStack {
            Form {
                SwiftUI.Section {
                    Text(verbatim: subjectLine).accessibilityIdentifier("report.subject")
                } header: { Text(verbatim: SafetyCopy.text("What you're reporting")) }
                SwiftUI.Section {
                    Picker(selection: $reason) {
                        ForEach(ContentReport.Reason.allCases, id: \.self) { reason in
                            Text(verbatim: SafetyCopy.text(reason.title)).tag(reason)
                        }
                    } label: { Text(verbatim: SafetyCopy.text("Reason")) }
                    .pickerStyle(.inline).labelsHidden()
                    .accessibilityIdentifier("report.reason")
                } header: { Text(verbatim: SafetyCopy.text("Reason")) }
                SwiftUI.Section {
                    TextField(SafetyCopy.text("What happened (optional)"), text: $note, axis: .vertical)
                        .lineLimit(2...5)
                        .onChange(of: note) { _, value in if value.count > ContentReport.noteLimit { note = String(value.prefix(ContentReport.noteLimit)) } }
                        .accessibilityIdentifier("report.note")
                } footer: { Text(verbatim: SafetyCopy.text("The support page is public, so don't add private details.")) }
                if let person = target.person, !session.blockedPeople.contains(person) {
                    SwiftUI.Section {
                        Toggle(isOn: $alsoBlock) { Text(verbatim: SafetyCopy.format("Also block %@ on this iPhone", SharedContentFilter.clean(person))) }
                            .frame(minHeight: StudioMetrics.hitTarget)
                            .accessibilityIdentifier("report.block")
                    }
                }
                SwiftUI.Section {
                    Text(verbatim: SafetyCopy.text("Send opens La Grilla's support page with the reason, the names and title you see here and your note. Recordings, projects and links are never included. We read every report and answer there."))
                        .font(.footnote).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    Link(destination: ContentReport.contact) { Text(verbatim: SafetyCopy.text("Open the support page")) }
                        .accessibilityIdentifier("report.contact")
                }
            }
            .navigationTitle(SafetyCopy.text("Report"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(SafetyCopy.text("Cancel")) { dismiss() }.accessibilityIdentifier("report.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(SafetyCopy.text("Send")) { send() }.accessibilityIdentifier("report.send")
                }
            }
        }
    }

    private var subjectLine: String {
        switch target.subject {
        case .song(let title, let author):
            author.map { SafetyCopy.format("Song “%@” shared by %@", SharedContentFilter.clean(title), SharedContentFilter.clean($0)) }
                ?? SafetyCopy.format("Song “%@”", SharedContentFilter.clean(title))
        case .roomParticipant(let name): SafetyCopy.format("%@ in the room nearby", SharedContentFilter.clean(name))
        case .claudeAnswer(let feature): SafetyCopy.format("A Claude answer in %@", feature)
        case .general: SafetyCopy.text("Something in La Grilla, such as a Claude answer or a shared song")
        }
    }

    private func send() {
        if alsoBlock, let person = target.person {
            if let block = target.block { block() } else { session.blockedPeople.block(person) }
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let url = ContentReport(subject: target.subject, reason: reason, note: note).url(appVersion: version)
        // UI tests stay in the app; everyone else finishes on the support page.
        if !Luz.uiTesting { openURL(url) }
        session.showToast(SafetyCopy.text("Thanks. Finish sending on the support page."))
        dismiss()
    }
}

/// 66 · Under a remix's credit (Export › Remix link): report the song, or block its author so their links stop opening.
struct RemixSafetyRow: View {
    @Bindable var session: Session
    let credit: RemixCredit
    @State private var report: ReportTarget?

    var body: some View {
        let author = credit.author.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        HStack(spacing: StudioMetrics.tight) {
            if let author, session.blockedPeople.contains(author) {
                Text(verbatim: SafetyCopy.format("You blocked %@. Their remix links don't open.", SharedContentFilter.clean(author)))
                    .font(.caption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("remix.blocked")
                Spacer(minLength: 0)
                Button(SafetyCopy.text("Unblock")) { session.blockedPeople.unblock(author) }
                    .buttonStyle(StudioQuietButtonStyle()).frame(minHeight: StudioMetrics.hitTarget)
                    .accessibilityIdentifier("remix.unblock")
            } else {
                Menu {
                    Button { report = ReportTarget(subject: .song(title: credit.title, author: author), person: author) } label: {
                        Label(SafetyCopy.text("Report…"), systemImage: "flag")
                    }
                    .accessibilityIdentifier("remix.report")
                    if let author {
                        Button { block(author) } label: { Label(SafetyCopy.format("Block %@", SharedContentFilter.clean(author)), systemImage: "hand.raised") }
                            .accessibilityIdentifier("remix.block")
                    }
                } label: {
                    Label(SafetyCopy.text("Report or block"), systemImage: "flag").font(.caption)
                        .frame(minHeight: StudioMetrics.hitTarget, alignment: .leading)
                }
                .accessibilityIdentifier("remix.safety")
                Spacer(minLength: 0)
            }
        }
        .sheet(item: $report) { target in ContentReportSheet(session: session, target: target) }
    }

    private func block(_ author: String) {
        session.blockedPeople.block(author)
        session.showToast(SafetyCopy.format("Blocked %@ on this iPhone", SharedContentFilter.clean(author)))
    }
}

/// 66 · Settings › Shared songs and rooms: who is blocked on this iPhone, Unblock, and a report to the support page.
struct SharedContentSettingsSection: View {
    @Bindable var session: Session
    @State private var report: ReportTarget?

    var body: some View {
        SwiftUI.Section {
            if session.blockedPeople.isEmpty {
                Text(verbatim: SafetyCopy.text("No one is blocked.")).foregroundStyle(.secondary).accessibilityIdentifier("safety.blocked.none")
            } else {
                ForEach(Array(session.blockedPeople.names.enumerated()), id: \.element) { index, name in
                    HStack(spacing: StudioMetrics.tight) {
                        Text(verbatim: SharedContentFilter.clean(name)).lineLimit(1)
                        Spacer(minLength: 0)
                        Button(SafetyCopy.text("Unblock")) { session.blockedPeople.unblock(name) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(Text(verbatim: SafetyCopy.format("Unblock %@", SharedContentFilter.clean(name))))
                            .accessibilityIdentifier("safety.unblock.\(index)")
                    }
                    .frame(minHeight: StudioMetrics.hitTarget)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("safety.blocked.\(index)")
                }
            }
            Button { report = ReportTarget(subject: .general) } label: { Label(SafetyCopy.text("Report a problem"), systemImage: "flag") }
                .accessibilityIdentifier("safety.report")
                .sheet(item: $report) { target in ContentReportSheet(session: session, target: target) }
        } header: {
            Text(verbatim: SafetyCopy.text("Shared songs and rooms"))
        } footer: {
            Text(verbatim: SafetyCopy.text("Remix links from people you block don't open, and they can't join your rooms. Blocking goes by the name they use and stays on this iPhone; there are no accounts. Names and words in songs from other people are filtered for strong language."))
        }
    }
}
