import BetterWisprCore
import SwiftUI

struct HistoryView: View {
    @Bindable var model: AppModel
    @State private var query = ""
    @State private var transcriptToDelete: Transcript?
    @State private var pendingCleanAll = false

    private var filteredHistory: [Transcript] {
        query.isEmpty ? model.history : model.history.filter { $0.text.localizedStandardContains(query) }
    }

    private var sections: [(title: String, items: [Transcript])] {
        var result: [(title: String, items: [Transcript])] = []
        let calendar = Calendar.current
        for transcript in filteredHistory {
            let title = Self.dayFormatter.string(from: transcript.createdAt)
            if let last = result.last, let first = last.items.first, calendar.isDate(first.createdAt, inSameDayAs: transcript.createdAt) {
                result[result.count - 1].items.append(transcript)
            } else {
                result.append((title, [transcript]))
            }
        }
        return result
    }

    @MainActor private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    var body: some View {
        ScrollView {
            // Rows are direct children of the lazy stack, so only visible ones are built however long History is.
            LazyVStack(alignment: .leading, spacing: 0) {
                PageSearchField(prompt: L10n.tr("Search dictations"), text: $query)
                if query.isEmpty, !model.failedDictations.isEmpty {
                    failedSection.padding(.top, 22)
                }
                ForEach(sections, id: \.title) { section in
                    SectionHeader(section.title)
                        .padding(.top, 22)
                        .padding(.bottom, 7)
                    ForEach(Array(section.items.enumerated()), id: \.element.id) { index, transcript in
                        let last = index == section.items.count - 1
                        TranscriptRow(
                            transcript: transcript,
                            onCopy: { model.copyTranscript(transcript) },
                            onDelete: { transcriptToDelete = transcript },
                            onEdit: { model.updateTranscript(transcript, text: $0) },
                            onRestore: { model.restoreOriginal(transcript) },
                            onCopySource: { model.copyText($0) },
                            expanded: true
                        )
                        .overlay(alignment: .top) { if index > 0 { Divider().padding(.leading, 54) } }
                        .background(.cardFill)
                        .clipShape(UnevenRoundedRectangle(
                            topLeadingRadius: index == 0 ? 10 : 0, bottomLeadingRadius: last ? 10 : 0,
                            bottomTrailingRadius: last ? 10 : 0, topTrailingRadius: index == 0 ? 10 : 0, style: .continuous))
                    }
                }
                if !filteredHistory.isEmpty {
                    Text(L10n.tr("%ld dictations", filteredHistory.count))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.top, 14)
                    if model.settings.learnCorrections {
                        footnote(L10n.tr("Fix a misheard word with the pencil and BetterWispr adds it to Vocabulary, so it is spelled right next time."))
                            .padding(.top, 6)
                    }
                }
                if filteredHistory.isEmpty && !(query.isEmpty && !model.failedDictations.isEmpty) {
                    Group {
                        if query.isEmpty {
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

    private var failedSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionHeader(L10n.tr("Not transcribed"))
            GroupCard {
                let action = model.transcriptionModel.recordingAction(onDevice: (L10n.tr("Transcribe"), L10n.tr("Transcribe this recording on the Transcribe page")))
                ForEach(Array(model.failedDictations.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider().padding(.leading, 54) }
                    HStack(spacing: 12) {
                        SymbolTile(symbol: "waveform.badge.exclamationmark", color: .orange, size: 28)
                        Text(item.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                        Spacer()
                        Button(action.title) { model.transcribeFailedDictation(item) }
                            .buttonStyle(.bordered)
                            .help(action.help)
                        Button { model.revealFailedDictation(item) } label: { Image(systemName: "folder") }
                            .help(L10n.tr("Show in Finder"))
                            .accessibilityLabel(L10n.tr("Show in Finder"))
                        Button { model.deleteFailedDictation(item) } label: { Image(systemName: "trash") }
                            .help(L10n.tr("Delete recording"))
                            .accessibilityLabel(L10n.tr("Delete recording"))
                    }
                    .buttonStyle(.borderless)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
            footnote(L10n.tr("When a dictation can’t be transcribed, BetterWispr keeps its audio on this Mac for up to 7 days, or less if Keep history is shorter. It keeps the newest 20, up to 1 GB, and leaves them out of backups."))
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

struct TranscriptRow: View {
    let transcript: Transcript
    let onCopy: () -> Void
    var onDelete: (() -> Void)?
    var onEdit: ((String) -> Void)?
    var onRestore: (() -> Void)?
    var onCopySource: ((String) -> Void)?
    var expanded = false
    @State private var draft: String?
    @State private var showsOriginal = false
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AppIconView(bundleID: transcript.appBundleID, size: 28)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                if let text = Binding($draft), let onEdit {
                    TextEditor(text: text)
                        .font(.body)
                        .scrollContentBackground(.visible)
                        .frame(minHeight: 60)
                        .accessibilityLabel(L10n.tr("Dictation text"))
                    HStack {
                        Spacer()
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
                } else {
                    Text(transcript.text)
                        .lineLimit(expanded ? nil : 3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 5) {
                    if let name = AppIconCache.name(for: transcript.appBundleID) { Text(name); Text(verbatim: "·") }
                    Text(durationLabel(transcript.duration)).monospacedDigit()
                    if expanded {
                        Text(verbatim: "·")
                        Text(transcript.modelName)
                        Text(verbatim: "·")
                        Text(transcript.language == "auto" ? L10n.tr("Auto language") : transcript.language.uppercased())
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                if expanded, let translation = transcript.translation {
                    let language = L10n.locale.localizedString(forLanguageCode: translation.targetLanguage) ?? translation.targetLanguage
                    HStack(spacing: 8) {
                        Text(L10n.tr("Translated to %@", language))
                        if let onCopySource {
                            Button(L10n.tr("Copy source text")) { onCopySource(translation.sourceText) }
                                .buttonStyle(.borderless)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if expanded && transcript.text != transcript.rawText {
                    original
                }
            }
            ZStack(alignment: .topTrailing) {
                Text(transcript.createdAt, format: .dateTime.hour().minute())
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .help(transcript.createdAt.formatted(date: .complete, time: .shortened))
                    .opacity(hovering || draft != nil ? 0 : 1)
                HStack(spacing: 2) {
                    Button(action: onCopy) { Image(systemName: "doc.on.doc").frame(width: 22, height: 22) }
                        .help(L10n.tr("Copy dictation"))
                        .accessibilityLabel(L10n.tr("Copy dictation"))
                    if onEdit != nil, draft == nil {
                        Button { draft = transcript.text } label: { Image(systemName: "pencil").frame(width: 22, height: 22) }
                            .help(L10n.tr("Fix dictation"))
                            .accessibilityLabel(L10n.tr("Fix dictation"))
                    }
                    if let onDelete {
                        Button(action: onDelete) { Image(systemName: "trash").frame(width: 22, height: 22) }
                            .help(L10n.tr("Delete dictation"))
                            .accessibilityLabel(L10n.tr("Delete dictation"))
                    }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .opacity(hovering || draft != nil ? 1 : 0)
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(hovering ? Color.primary.opacity(0.03) : .clear)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(.ui, value: hovering)
    }

    private var original: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { showsOriginal.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .rotationEffect(.degrees(showsOriginal ? 90 : 0))
                    Text(L10n.tr("Original transcription"))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsOriginal ? L10n.tr("Expanded") : L10n.tr("Collapsed"))
            if showsOriginal {
                Text(transcript.rawText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let onRestore, transcript.text != transcript.rawText.trimmingCharacters(in: .whitespacesAndNewlines) {
                    Button(L10n.tr("Use Original"), action: onRestore)
                        .help(L10n.tr("Replace the cleaned-up text with exactly what was transcribed"))
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.top, 2)
    }
}
