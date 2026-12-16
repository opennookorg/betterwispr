import BetterWisprCore
import SwiftUI

/// One day of History, newest first.
private struct HistoryDay: Identifiable {
    let start: Date
    var items: [Transcript]
    var id: Date { start }

    static func group(_ history: [Transcript]) -> [HistoryDay] {
        var days: [HistoryDay] = []
        let calendar = Calendar.current
        for transcript in history {
            let start = calendar.startOfDay(for: transcript.createdAt)
            if days.last?.start == start {
                days[days.count - 1].items.append(transcript)
            } else {
                days.append(HistoryDay(start: start, items: [transcript]))
            }
        }
        return days
    }
}

struct HistoryView: View {
    @Bindable var model: AppModel
    @State private var query = ""
    @State private var appFilter: String?
    @State private var expandedID: Transcript.ID?
    @State private var transcriptToDelete: Transcript?
    @State private var pendingCleanAll = false

    private var isFiltering: Bool { !query.isEmpty || appFilter != nil }

    private var filteredHistory: [Transcript] {
        guard isFiltering else { return model.history }
        return model.history.filter { transcript in
            (appFilter == nil || transcript.appBundleID == appFilter)
                && (query.isEmpty || transcript.text.localizedStandardContains(query))
        }
    }

    /// Apps that received a dictation, for the app filter.
    private var apps: [(id: String, name: String)] {
        Set(model.history.compactMap(\.appBundleID))
            .map { (id: $0, name: AppIconCache.name(for: $0) ?? $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The newest day starts open and older days start closed; a search or app filter opens every matching day.
    private func isOpen(_ day: HistoryDay, at index: Int) -> Bool {
        isFiltering || (index == 0) != model.historyToggledDays.contains(day.start)
    }

    private func toggle(_ day: HistoryDay) {
        withAnimation(.ui) {
            if model.historyToggledDays.remove(day.start) == nil { model.historyToggledDays.insert(day.start) }
        }
    }

    var body: some View {
        let days = HistoryDay.group(filteredHistory)
        ScrollView {
            // Rows are direct children of the lazy stack, so only visible ones are built however long History is.
            LazyVStack(alignment: .leading, spacing: 0) {
                searchBar
                if !isFiltering, !model.failedDictations.isEmpty {
                    FailedDictationsBanner(model: model).padding(.top, 16)
                }
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    if index == 1, !isFiltering {
                        SectionHeader(L10n.tr("Earlier")).padding(.top, 22)
                    }
                    if isOpen(day, at: index) {
                        DayHeader(day: day, collapsible: !isFiltering) { toggle(day) }
                            .padding(.top, index == 1 && !isFiltering ? 9 : 22)
                            .padding(.bottom, 7)
                        ForEach(Array(day.items.enumerated()), id: \.element.id) { row, transcript in
                            transcriptRow(transcript, first: row == 0, last: row == day.items.count - 1)
                        }
                    } else {
                        ClosedDayRow(day: day) { toggle(day) }
                            .padding(.top, index == 1 ? 7 : 8)
                    }
                }
                if !filteredHistory.isEmpty {
                    if isFiltering {
                        footnote(L10n.tr("%ld dictations", filteredHistory.count)).padding(.top, 14)
                    }
                    if model.settings.learnCorrections {
                        footnote(L10n.tr("Fix a misheard word with the pencil and BetterWispr adds it to Vocabulary, so it is spelled right next time."))
                            .padding(.top, isFiltering ? 6 : 14)
                    }
                }
                if filteredHistory.isEmpty && !(!isFiltering && !model.failedDictations.isEmpty) {
                    Group {
                        if !isFiltering {
                            ContentUnavailableView(
                                L10n.tr("No Dictations"),
                                systemImage: "clock",
                                description: Text(L10n.tr("Your saved dictations will appear here. Start speaking with %@.", String(model.settings.shortcut.displayName)))
                            )
                        } else {
                            ContentUnavailableView.search(text: query)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 22)
            .padding(.bottom, 40)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .toolbar {
            ToolbarItem {
                Button(L10n.tr("Clean now…"), role: .destructive) { pendingCleanAll = true }
                    .disabled(model.history.isEmpty && model.failedDictations.isEmpty)
                    .help(L10n.tr("Delete every saved dictation right away"))
                    .accessibilityLabel(L10n.tr("Clean now"))
            }
        }
        .onChange(of: model.history) {
            if let appFilter, !apps.contains(where: { $0.id == appFilter }) { self.appFilter = nil }
        }
        .alert(L10n.tr("Delete this dictation?"), isPresented: Binding(
            get: { transcriptToDelete != nil },
            set: { if !$0 { transcriptToDelete = nil } }
        )) {
            Button(L10n.tr("Cancel"), role: .cancel) { transcriptToDelete = nil }
            Button(L10n.tr("Delete"), role: .destructive) {
                if let transcriptToDelete { model.deleteTranscript(transcriptToDelete) }
                transcriptToDelete = nil
            }
        } message: {
            Text(L10n.tr("This removes the saved text from this Mac. It cannot be undone."))
        }
        .alert(L10n.tr("Delete all dictations?"), isPresented: $pendingCleanAll) {
            Button(L10n.tr("Clean now"), role: .destructive) { model.deleteAllHistory() }
            Button(L10n.tr("Cancel"), role: .cancel) {}
        } message: {
            Text(model.cleanAllHistoryMessage)
        }
    }

    private var searchBar: some View {
        PageSearchField(prompt: L10n.tr("Search dictations"), text: $query) {
            let apps = apps
            if apps.count > 1 || appFilter != nil {
                Picker(L10n.tr("App"), selection: $appFilter) {
                    Text(L10n.tr("All Apps")).tag(String?.none)
                    Divider()
                    ForEach(apps, id: \.id) { app in
                        Label {
                            Text(verbatim: app.name)
                        } icon: {
                            if let icon = AppIconCache.menuIcon(for: app.id) { Image(nsImage: icon) }
                        }
                        .tag(Optional(app.id))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .help(L10n.tr("Show dictations from one app"))
            }
        }
    }

    private func transcriptRow(_ transcript: Transcript, first: Bool, last: Bool) -> some View {
        TranscriptRow(
            transcript: transcript,
            isExpanded: expandedID == transcript.id,
            onToggle: { withAnimation(.ui) { expandedID = expandedID == transcript.id ? nil : transcript.id } },
            onCopy: { model.copyTranscript(transcript) },
            onDelete: { transcriptToDelete = transcript },
            onEdit: { model.updateTranscript(transcript, text: $0) },
            onRestore: { model.restoreOriginal(transcript) },
            onCopySource: { model.copyText($0) }
        )
        .overlay(alignment: .top) { if !first { Divider().padding(.leading, TranscriptRow.textInset) } }
        .background(.cardFill)
        .clipShape(UnevenRoundedRectangle(
            topLeadingRadius: first ? 10 : 0, bottomLeadingRadius: last ? 10 : 0,
            bottomTrailingRadius: last ? 10 : 0, topTrailingRadius: first ? 10 : 0, style: .continuous))
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

@MainActor private let dayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.locale = L10n.locale
    formatter.dateStyle = .full
    formatter.timeStyle = .none
    formatter.doesRelativeDateFormatting = true
    return formatter
}()

/// "12 dictations · 840 words · 6 min" for one day.
@MainActor private func daySummary(_ day: HistoryDay) -> String {
    let seconds = day.items.reduce(0) { $0 + $1.duration }
    let units: Set<Duration.UnitsFormatStyle.Unit> = seconds >= 60 ? [.hours, .minutes] : [.seconds]
    let time = Duration.seconds(seconds).formatted(.units(allowed: units, width: .abbreviated).locale(L10n.locale))
    return [
        L10n.tr("%ld dictations", day.items.count),
        L10n.tr("%ld words", day.items.reduce(0) { $0 + $1.wordCount }),
        time,
    ].joined(separator: " · ")
}

/// The title of an open day; it closes the day unless a search or filter is showing every match.
private struct DayHeader: View {
    let day: HistoryDay
    let collapsible: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if collapsible {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                Text(dayFormatter.string(from: day.start))
                    .fontWeight(.semibold)
                Spacer(minLength: 8)
                Text(daySummary(day))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!collapsible)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(L10n.tr("Expanded"))
        .help(collapsible ? L10n.tr("Collapse") : "")
    }
}

/// A closed day: its date, the apps it went to and its totals. Click to open it.
private struct ClosedDayRow: View {
    let day: HistoryDay
    let action: () -> Void
    @State private var hovering = false

    private var apps: [String] {
        var seen = Set<String>()
        return day.items.compactMap(\.appBundleID).filter { seen.insert($0).inserted }.prefix(3).map { $0 }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text(dayFormatter.string(from: day.start))
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: -4) {
                    ForEach(apps, id: \.self) { AppIconView(bundleID: $0, size: 18) }
                }
                Text(daySummary(day))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(hovering ? Color.primary.opacity(0.03) : .clear)
            .background(.cardFill)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.cardStroke))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.ui, value: hovering)
        .accessibilityValue(L10n.tr("Collapsed"))
        .help(L10n.tr("Expand"))
    }
}

/// Recordings that failed to transcribe, kept so they can be transcribed later.
private struct FailedDictationsBanner: View {
    let model: AppModel

    var body: some View {
        let items = model.failedDictations
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                SymbolTile(symbol: "waveform.badge.exclamationmark", color: .orange, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(L10n.tr("%ld recordings weren’t transcribed", items.count))
                            .fontWeight(.semibold)
                        Image(systemName: "info.circle")
                            .foregroundStyle(.secondary)
                            .help(policy)
                            .accessibilityLabel(policy)
                    }
                    if items.count == 1, let item = items.first {
                        date(item).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if items.count == 1, let item = items.first { actions(item) }
            }
            if items.count > 1 {
                ForEach(items) { item in
                    Divider().padding(.top, 8)
                    HStack {
                        date(item)
                        Spacer()
                        actions(item)
                    }
                    .padding(.top, 8)
                }
                .padding(.leading, 40)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.07), in: .rect(cornerRadius: 10, style: .continuous))
        .background(.cardFill, in: .rect(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.3)))
    }

    private var policy: String {
        L10n.tr("When a dictation can’t be transcribed, BetterWispr keeps its audio on this Mac for up to 7 days, or less if Keep history is shorter. It keeps the newest 20, up to 1 GB, and leaves them out of backups.")
    }

    private func date(_ item: FailedDictation) -> Text {
        Text(item.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute())
    }

    private func actions(_ item: FailedDictation) -> some View {
        let action = model.transcriptionModel.recordingAction(onDevice: (L10n.tr("Transcribe"), L10n.tr("Transcribe this recording on the Transcribe page")))
        return HStack(spacing: 6) {
            Button(action.title) { model.transcribeFailedDictation(item) }
                .buttonStyle(.bordered)
                .tint(.orange)
                .help(action.help)
            Menu {
                Button(L10n.tr("Show in Finder")) { model.revealFailedDictation(item) }
                Button(L10n.tr("Delete recording"), role: .destructive) { model.deleteFailedDictation(item) }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L10n.tr("More"))
            .accessibilityLabel(L10n.tr("More"))
        }
    }
}

struct TranscriptRow: View {
    let transcript: Transcript
    let isExpanded: Bool
    let onToggle: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void
    let onEdit: (String) -> Void
    let onRestore: () -> Void
    let onCopySource: (String) -> Void
    @State private var draft: String?
    @State private var showsOriginal = false
    @State private var hovering = false

    static let timeWidth: CGFloat = 62
    /// Where the text starts, for separators that leave the time column clear.
    static let textInset: CGFloat = 12 + timeWidth + 12

    private var cleanedUp: Bool { transcript.text != transcript.rawText }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(transcript.createdAt, format: .dateTime.hour().minute())
                .font(.callout)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: Self.timeWidth, alignment: .trailing)
                .help(transcript.createdAt.formatted(date: .complete, time: .shortened))
            VStack(alignment: .leading, spacing: 4) {
                if let text = Binding($draft) {
                    editor(text)
                } else if isExpanded {
                    Text(transcript.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(transcript.text)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                meta
                if isExpanded, draft == nil { details }
            }
            trailing
        }
        .padding(.leading, 12)
        .padding(.trailing, 14)
        .padding(.vertical, 9)
        .background(isExpanded ? Color.accentColor.opacity(0.07) : hovering ? Color.primary.opacity(0.03) : .clear)
        .overlay(alignment: .leading) {
            if isExpanded { Rectangle().fill(Color.accentColor).frame(width: 3) }
        }
        .contentShape(.rect)
        .onTapGesture { if !isExpanded, draft == nil { onToggle() } }
        .onHover { hovering = $0 }
        .animation(.ui, value: hovering)
        .onChange(of: isExpanded) { if !isExpanded { draft = nil } }
        .accessibilityAction(named: isExpanded ? L10n.tr("Collapse") : L10n.tr("Expand"), onToggle)
    }

    private var meta: some View {
        HStack(spacing: 5) {
            if let name = AppIconCache.name(for: transcript.appBundleID) {
                AppIconView(bundleID: transcript.appBundleID, size: 14)
                Text(name)
                Text(verbatim: "·")
            }
            Text(durationLabel(transcript.duration)).monospacedDigit()
            if cleanedUp, transcript.translation == nil { TagChip(title: L10n.tr("Cleaned up"), color: .accentColor) }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    @ViewBuilder private var trailing: some View {
        if isExpanded {
            Button(action: onToggle) { Image(systemName: "chevron.up").frame(width: 22, height: 22) }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(L10n.tr("Collapse"))
                .accessibilityLabel(L10n.tr("Collapse"))
        } else {
            HStack(spacing: 2) {
                Button(action: onCopy) { Image(systemName: "doc.on.doc").frame(width: 22, height: 22) }
                    .help(L10n.tr("Copy dictation"))
                    .accessibilityLabel(L10n.tr("Copy dictation"))
                if draft == nil {
                    Button(action: startFixing) { Image(systemName: "pencil").frame(width: 22, height: 22) }
                        .help(L10n.tr("Fix dictation"))
                        .accessibilityLabel(L10n.tr("Fix dictation"))
                }
                Button(action: onDelete) { Image(systemName: "trash").frame(width: 22, height: 22) }
                    .help(L10n.tr("Delete dictation"))
                    .accessibilityLabel(L10n.tr("Delete dictation"))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .opacity(hovering ? 1 : 0)
        }
    }

    private func startFixing() {
        draft = transcript.text
        if !isExpanded { onToggle() }
    }

    private func editor(_ text: Binding<String>) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            TextEditor(text: text)
                .font(.body)
                .scrollContentBackground(.visible)
                .frame(minHeight: 60)
                .accessibilityLabel(L10n.tr("Dictation text"))
            HStack {
                Button(L10n.tr("Cancel")) { draft = nil }
                    .keyboardShortcut(.cancelAction)
                Button(L10n.tr("Save")) {
                    onEdit(text.wrappedValue)
                    draft = nil
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .controlSize(.small)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { facts }
                VStack(alignment: .leading, spacing: 3) { facts }
            }
            .font(.callout)
            if let translation = transcript.translation {
                let language = L10n.locale.localizedString(forLanguageCode: translation.targetLanguage) ?? translation.targetLanguage
                HStack(spacing: 8) {
                    Text(L10n.tr("Translated to %@", language))
                    Button(L10n.tr("Copy source text")) { onCopySource(translation.sourceText) }
                        .buttonStyle(.borderless)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if cleanedUp { original }
            HStack(spacing: 8) {
                Button(L10n.tr("Copy"), systemImage: "doc.on.doc", action: onCopy)
                Button(L10n.tr("Fix…"), systemImage: "pencil", action: startFixing)
                Spacer(minLength: 8)
                Button(L10n.tr("Delete"), role: .destructive, action: onDelete)
            }
            .controlSize(.small)
        }
        .padding(.top, 6)
    }

    @ViewBuilder private var facts: some View {
        fact(L10n.tr("Model"), transcript.modelName)
        fact(L10n.tr("Language"), transcript.language == "auto"
             ? L10n.tr("Auto language")
             : L10n.locale.localizedString(forLanguageCode: transcript.language) ?? transcript.language.uppercased())
        fact(L10n.tr("Words"), transcript.wordCount.formatted())
        Text(transcript.createdAt.formatted(.dateTime.locale(L10n.locale).weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
            .lineLimit(1)
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(verbatim: value)
        }
        .lineLimit(1)
    }

    private var original: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.ui) { showsOriginal.toggle() } } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .rotationEffect(.degrees(showsOriginal ? 90 : 0))
                    Text(L10n.tr("Original transcription"))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityValue(showsOriginal ? L10n.tr("Expanded") : L10n.tr("Collapsed"))
            if showsOriginal {
                // Translation changes the language, so show the unmarked original in that case.
                let changes = transcript.translation == nil ? TranscriptDiff.changes(from: transcript.rawText, to: transcript.text) : nil
                Text(changes.map(Self.marked) ?? AttributedString(transcript.rawText))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.cardStroke))
                    .accessibilityLabel(transcript.rawText)
                HStack(spacing: 10) {
                    if changes != nil {
                        Text(L10n.tr("Struck-through words were removed by cleanup. Highlighted words were added."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if transcript.text != transcript.rawText.trimmingCharacters(in: .whitespacesAndNewlines) {
                        Button(L10n.tr("Use Original"), action: onRestore)
                            .controlSize(.small)
                            .help(L10n.tr("Replace the cleaned-up text with exactly what was transcribed"))
                    }
                }
            }
        }
        .font(.callout)
    }

    /// The original words, with those cleanup removed struck through and those it added highlighted.
    private static func marked(_ changes: [TranscriptDiff.Change]) -> AttributedString {
        var result = AttributedString()
        for (index, change) in changes.enumerated() {
            if index > 0 { result += AttributedString(" ") }
            switch change {
            case .same(let word):
                result += AttributedString(word)
            case .removed(let word):
                var part = AttributedString(word)
                part.strikethroughStyle = .single
                part.foregroundColor = .red
                result += part
            case .added(let word):
                var part = AttributedString(word)
                part.foregroundColor = .green
                part.backgroundColor = Color.green.opacity(0.14)
                result += part
            }
        }
        return result
    }
}
