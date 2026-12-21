import AppKit
import BetterWisprCore
import SwiftUI
import UniformTypeIdentifiers

struct TranscribeView: View {
    @Bindable var model: AppModel
    @State private var transcriptToDelete: UUID?

    private var transcriptions: TranscriptionModel { model.transcriptions }

    var body: some View {
        VStack(spacing: 0) {
            if let error = transcriptions.error {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(error).textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button { transcriptions.error = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(L10n.tr("Dismiss transcription message"))
                }
                .font(.callout)
                .padding(12)
                .background(.orange.opacity(0.1))
            }
            if let transcript = transcriptions.selectedID.flatMap(transcriptions.transcript) {
                TranscriptDetail(transcriptions: transcriptions, transcript: transcript) { transcriptToDelete = $0 }
                    .id(transcript.id)
            } else {
                TranscribeHome(model: model) { transcriptToDelete = $0 }
            }
        }
        .background(.pageFill)
        .alert(L10n.tr("Delete this transcript?"), isPresented: Binding(
            get: { transcriptToDelete != nil },
            set: { if !$0 { transcriptToDelete = nil } }
        )) {
            Button(L10n.tr("Cancel"), role: .cancel) { transcriptToDelete = nil }
            Button(L10n.tr("Delete"), role: .destructive) {
                if let transcriptToDelete { transcriptions.delete(id: transcriptToDelete) }
                transcriptToDelete = nil
            }
        } message: {
            Text(L10n.tr("This removes the transcript from this Mac. It cannot be undone."))
        }
    }
}

private struct TranscribeHome: View {
    @Bindable var model: AppModel
    let onDelete: (UUID) -> Void
    @State private var link = ""
    @State private var importing = false
    @State private var dropTargeted = false
    @State private var javaScriptRuntime = YTDLP.javaScriptRuntime

    private var transcriptions: TranscriptionModel { model.transcriptions }
    private var busy: Bool { transcriptions.job != nil }

    var body: some View {
        PageColumn(spacing: 24) {
            if let job = transcriptions.job { JobCard(job: job) { transcriptions.cancel() } }
            dropZone
            VStack(alignment: .leading, spacing: 7) {
                SectionHeader(L10n.tr("Video link"))
                GroupCard {
                    linkField
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
                ytDLPStatus
                    .padding(.horizontal, 4)
            }
            transcriptList
        }
        .animation(.ui, value: transcriptions.job == nil)
    }

    private var modelMenu: some View {
        HStack(spacing: 14) {
            Menu {
                Picker(L10n.tr("Transcription model"), selection: Binding(
                    get: { model.transcriptionModel.id },
                    set: { transcriptions.modelID = $0 }
                )) {
                    ForEach(model.models.filter(model.isModelInstalled)) { speechModel in
                        Text(speechModel.localizedName).tag(speechModel.id)
                    }
                }
                .pickerStyle(.inline)
                Text(model.transcriptionModel.processingLocation.disclosure)
                Button(L10n.tr("Manage models…")) { model.selectedPage = .models }
            } label: {
                Label(model.transcriptionModel.localizedName, systemImage: model.transcriptionModel.processingLocation.isOnDevice ? "cpu" : "network")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(busy)
            .help(L10n.tr("Speech model for files and links"))
            .accessibilityLabel(L10n.tr("Transcription model, %@", String(model.transcriptionModel.localizedName)))
        }
    }

    private var dropZone: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: 48, height: 48)
                .background(Color.accentColor.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            Text(L10n.tr("Drop an audio or video file"))
                .font(.system(size: 15, weight: .semibold))
                .padding(.top, 2)
            Text(MediaAudioError.formats)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(L10n.tr("Choose File…")) { importing = true }
                .controlSize(.large)
                .disabled(busy)
                .padding(.top, 6)
            modelMenu
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .padding(.horizontal, 20)
        .background(dropTargeted ? AnyShapeStyle(Color.accentColor.opacity(0.08)) : AnyShapeStyle(.cardFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(dropTargeted ? Color.accentColor : Color.primary.opacity(0.2), style: StrokeStyle(lineWidth: 1.2, dash: [6, 4]))
        )
        .animation(.ui, value: dropTargeted)
        .dropDestination(for: URL.self) { urls, _ in
            guard !busy, let file = urls.first(where: \.isFileURL) else { return false }
            model.transcribe(file: file)
            return true
        } isTargeted: { dropTargeted = $0 && !busy }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio, .movie]) { result in
            switch result {
            case .success(let file): model.transcribe(file: file)
            case .failure(let error): transcriptions.error = error.localizedDescription
            }
        }
    }

    private var linkField: some View {
        HStack(spacing: 8) {
            Image(systemName: "link").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(L10n.tr("Paste a video link"), text: $link)
                .textFieldStyle(.plain)
                .onSubmit(transcribeLink)
                .accessibilityLabel(L10n.tr("Video link"))
            Button(L10n.tr("Transcribe"), action: transcribeLink)
                .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty || transcriptions.ytDLP == nil || busy)
        }
    }

    private var ytDLPStatus: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let ytDLP = transcriptions.ytDLP {
                HStack(spacing: 8) {
                    Text(L10n.tr("Links use yt-dlp at %@", String(ytDLP.path)))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    if ytDLP == YTDLP.installed {
                        Button(transcriptions.isInstallingYTDLP ? L10n.tr("Updating…") : L10n.tr("Update")) { transcriptions.installYTDLP() }
                            .buttonStyle(.link)
                            .disabled(transcriptions.isInstallingYTDLP || busy)
                    }
                }
                if javaScriptRuntime == nil {
                    Text(L10n.tr("If YouTube links fail, install Deno with brew install deno so yt-dlp can read YouTube fully."))
                        .textSelection(.enabled)
                }
            } else {
                Text(L10n.tr("Links need yt-dlp, a free open-source downloader. BetterWispr downloads it from GitHub and checks it against the published checksum only when you install it."))
                    .fixedSize(horizontal: false, vertical: true)
                Button(transcriptions.isInstallingYTDLP ? L10n.tr("Installing yt-dlp…") : L10n.tr("Install yt-dlp")) { transcriptions.installYTDLP() }
                    .disabled(transcriptions.isInstallingYTDLP)
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private var transcriptList: some View {
        if transcriptions.transcripts.isEmpty {
            Text(L10n.tr("Your transcripts appear here."))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        } else {
            ForEach(MeetingSection.group(transcriptions.transcripts), id: \.title) { section in
                VStack(alignment: .leading, spacing: 7) {
                    SectionHeader(section.title)
                    GroupCard {
                        ForEach(Array(section.meetings.enumerated()), id: \.element.id) { index, transcript in
                            if index > 0 { Divider().padding(.leading, 56) }
                            TranscriptionRow(transcriptions: transcriptions, transcript: transcript, onDelete: onDelete)
                        }
                    }
                }
            }
        }
    }

    private func transcribeLink() {
        guard !link.trimmingCharacters(in: .whitespaces).isEmpty, transcriptions.ytDLP != nil, !busy else { return }
        model.transcribe(link: link)
        if transcriptions.job != nil { link = "" }
    }
}

private struct JobCard: View {
    let job: TranscriptionJob
    let onCancel: () -> Void

    var body: some View {
        Card {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(job.title)
                        .font(.system(size: 15, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    ProgressView(value: fraction)
                        .accessibilityLabel(status)
                    Text("\(status) · \(job.modelName)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Button(L10n.tr("Cancel"), action: onCancel)
            }
        }
    }

    private var fraction: Double? {
        switch job.stage {
        case .downloading(let done): done
        case .transcribing(let done): done
        case .reading, .findingSpeakers, nil: nil
        }
    }

    private var status: String {
        switch job.stage {
        case nil: L10n.tr("Loading the speech model…")
        case .downloading(let done): L10n.tr("Downloading audio…") + (done.map { " \(Int($0 * 100))%" } ?? "")
        case .reading: L10n.tr("Reading audio…")
        case .transcribing(let done): L10n.tr("Transcribing… %@%%", String(Int(done * 100)))
        case .findingSpeakers: L10n.tr("Telling the voices apart…")
        }
    }
}

private struct TranscriptionRow: View {
    let transcriptions: TranscriptionModel
    let transcript: Meeting
    let onDelete: (UUID) -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            SymbolTile(symbol: "waveform", color: .red, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(transcript.localizedDisplayTitle).lineLimit(1)
                Text("\(durationLabel(transcript.duration)) · \(transcript.modelName)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            Text(transcript.createdAt.formatted(date: .omitted, time: .shortened))
                .font(.callout)
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(hovering ? Color.primary.opacity(0.035) : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { transcriptions.selectedID = transcript.id }
        .contextMenu {
            Button(L10n.tr("Open")) { transcriptions.selectedID = transcript.id }
            Button(L10n.tr("Copy transcript")) { transcriptions.copy(transcript.id) }
            Divider()
            Button(L10n.tr("Delete transcript…"), role: .destructive) { onDelete(transcript.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { transcriptions.selectedID = transcript.id }
    }
}

private struct TranscriptDetail: View {
    let transcriptions: TranscriptionModel
    let transcript: Meeting
    let onDelete: (UUID) -> Void

    var body: some View {
        VStack(spacing: 0) {
            bar
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(transcript.localizedDisplayTitle)
                            .font(.system(size: 34, weight: .regular, design: .serif))
                            .textSelection(.enabled)
                        Text("\(transcript.createdAt.noteDay) · \(durationLabel(transcript.duration)) · \(transcript.modelName)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .help(transcript.createdAt.formatted(date: .long, time: .shortened))
                    }
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(transcript.segments) { segment in
                            SegmentRow(segment: segment, label: transcript.localizedVoiceLabel(segment), isCited: false, canChangeSpeaker: false) { EmptyView() }
                        }
                    }
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 26)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var bar: some View {
        HStack(spacing: 4) {
            Button { transcriptions.selectedID = nil } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 30, height: 30)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(L10n.tr("All transcripts"))
            .accessibilityLabel(L10n.tr("All transcripts"))
            Spacer()
            Menu {
                Button(L10n.tr("Plain Text (.txt)…")) { export(transcript.transcriptionText, as: .plainText) }
                Button(L10n.tr("Markdown (.md)…")) {
                    export(transcript.transcriptionMarkdown, as: UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText)
                }
            } label: {
                Label(L10n.tr("Export"), systemImage: "square.and.arrow.up")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 8)
            Button { transcriptions.copy(transcript.id) } label: { Label(L10n.tr("Copy all"), systemImage: "doc.on.doc") }
                .help(L10n.tr("Copy the whole transcript"))
            Button { onDelete(transcript.id) } label: { Image(systemName: "trash") }
                .frame(width: 30, height: 30)
                .help(L10n.tr("Delete transcript…"))
                .accessibilityLabel(L10n.tr("Delete transcript"))
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    private func export(_ text: String, as type: UTType) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = transcript.displayTitle.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch {
            transcriptions.error = L10n.tr("Couldn’t export the transcript. %@", String(error.localizedDescription))
        }
    }
}
