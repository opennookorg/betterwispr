import BetterWisprCore
import SwiftUI

struct MeetingsView: View {
    @Bindable var model: AppModel
    @State private var meetingToDelete: UUID?
    @State private var asking: AskQuestion?
    @State private var citation: MeetingLine?

    private var meetings: MeetingModel { model.meetings }

    var body: some View {
        VStack(spacing: 0) {
            MessageBanner(message: Bindable(meetings).message, dismissal: L10n.tr("Dismiss meeting message"))
            MessageBanner(message: Bindable(meetings).voicesMessage, dismissal: L10n.tr("Dismiss remembered voices message"))
            if let meeting = meetings.selectedID.flatMap(meetings.meeting) {
                noteBar(meeting)
                MeetingDetailView(model: model, id: meeting.id, citation: $citation).id(meeting.id)
            } else {
                NotesHome(model: model, onDelete: { meetingToDelete = $0 }, asking: $asking, onCite: cite)
            }
        }
        .animation(.ui, value: [meetings.message, meetings.voicesMessage])
        .background(.pageFill)
        .answering($asking, in: .allMeetings, model: model)
        .alert(L10n.tr("Delete this meeting?"), isPresented: Binding(
            get: { meetingToDelete != nil },
            set: { if !$0 { meetingToDelete = nil } }
        )) {
            Button(L10n.tr("Cancel"), role: .cancel) { meetingToDelete = nil }
            Button(L10n.tr("Delete"), role: .destructive) {
                if let meetingToDelete { meetings.delete(meetingToDelete) }
                meetingToDelete = nil
            }
        } message: {
            Text(meetings.remembersVoices
                ? L10n.tr("This removes the meeting, its notes and transcript from this Mac and forgets the voices named in it. It cannot be undone.")
                : L10n.tr("This removes the meeting, its notes and transcript from this Mac. It cannot be undone."))
        }
    }

    private func cite(_ line: MeetingLine) {
        citation = line
        meetings.selectedID = line.meetingID
    }

    private func noteBar(_ meeting: Meeting) -> some View {
        let index = meetings.meetings.firstIndex { $0.id == meeting.id }
        return HStack(spacing: 4) {
            Button { meetings.selectedID = nil } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 30, height: 30)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(L10n.tr("All notes"))
            .accessibilityLabel(L10n.tr("All notes"))
            Spacer()
            Menu {
                Button { meetings.generateNotes(meeting.id) } label: {
                    Label(meeting.summary == nil ? L10n.tr("Generate summary") : L10n.tr("Regenerate summary"), systemImage: "sparkles")
                }
                .disabled(!meeting.hasContent || meetings.isActive(meeting.id) || meetings.notesAvailability != .available)
                Button { meetings.copy(meeting.id, transcriptOnly: true) } label: {
                    Label(L10n.tr("Copy transcript"), systemImage: "text.quote")
                }
                .disabled(meeting.segments.isEmpty)
                Divider()
                Button(role: .destructive) { meetingToDelete = meeting.id } label: {
                    Label(L10n.tr("Delete meeting…"), systemImage: "trash")
                }
                .disabled(meetings.isActive(meeting.id))
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.horizontal, 8)
            .help(L10n.tr("More meeting actions"))
            .accessibilityLabel(L10n.tr("More meeting actions"))
            Button { meetings.copy(meeting.id) } label: { Label(L10n.tr("Copy"), systemImage: "doc.on.doc") }
                .help(L10n.tr("Copy notes and transcript"))
            Group {
                Button { meetings.selectedID = index.map { meetings.meetings[$0 - 1].id } } label: { Image(systemName: "chevron.left") }
                    .disabled(index.map { $0 == 0 } ?? true)
                    .help(L10n.tr("Newer note"))
                    .accessibilityLabel(L10n.tr("Newer note"))
                Button { meetings.selectedID = index.map { meetings.meetings[$0 + 1].id } } label: { Image(systemName: "chevron.right") }
                    .disabled(index.map { $0 + 1 == meetings.meetings.count } ?? true)
                    .help(L10n.tr("Older note"))
                    .accessibilityLabel(L10n.tr("Older note"))
                Button { model.onShowNotetaker?(meeting.id) } label: { Image(systemName: "rectangle.righthalf.inset.filled") }
                    .help(L10n.tr("Open beside your call"))
                    .accessibilityLabel(L10n.tr("Open beside your call"))
            }
            .frame(width: 30, height: 30)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }
}

private struct NotesHome: View {
    @Bindable var model: AppModel
    let onDelete: (UUID) -> Void
    @Binding var asking: AskQuestion?
    let onCite: (MeetingLine) -> Void
    @State private var query = ""

    private var meetings: MeetingModel { model.meetings }
    private var filtered: [Meeting] {
        query.isEmpty ? meetings.meetings : meetings.meetings.filter { $0.matches(query) }
    }

    var body: some View {
        PageColumn {
            hero
            if !meetings.meetings.isEmpty {
                PageSearchField(prompt: L10n.tr("Search notes"), text: $query)
                    .accessibilityLabel(L10n.tr("Search meeting notes"))
                AskPanel(model: model, thread: .allMeetings, placeholder: L10n.tr("Ask about all your meetings"), asking: $asking, onCite: onCite)
            }
            if filtered.isEmpty, !query.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.tr("No matching notes")).font(.headline)
                    Text(L10n.tr("Try another title or phrase.")).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            } else {
                ForEach(MeetingSection.group(filtered), id: \.title) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(section.title)
                        GroupCard {
                            ForEach(Array(section.meetings.enumerated()), id: \.element.id) { index, meeting in
                                if index > 0 { Divider().padding(.leading, 56) }
                                NoteRow(meetings: meetings, meeting: meeting, onDelete: onDelete)
                            }
                        }
                    }
                }
            }
        }
        .animation(.ui, value: meetings.meetings.map(\.id))
        .animation(.ui, value: meetings.capturingID)
        .animation(.ui, value: asking?.id)
    }

    /// The meeting being recorded, or an invitation to start one, with the notetaker's controls.
    private var hero: some View {
        let capturing = meetings.capturingID.flatMap(meetings.meeting)
        return HeroCard(stroke: capturing != nil ? .red.opacity(0.35) : .cardStroke) {
            HeroBadge(symbol: capturing == nil ? "note.text" : "waveform", color: .red, isActive: capturing != nil)
        } content: {
            ZStack(alignment: .leading) {
                invitation.opacity(capturing == nil ? 1 : 0).accessibilityHidden(capturing != nil)
                if let capturing { recording(capturing).transition(.opacity) }
            }
        } actions: {
            NotetakerSettings(model: model)
            Button {
                if capturing != nil { meetings.stop() } else { model.startNotetaker() }
            } label: {
                SteadyLabel(states: [(L10n.tr("Start Notetaker"), "record.circle"), (L10n.tr("Stop Notetaker"), "stop.fill")], current: capturing == nil ? 0 : 1)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .disabled(capturing == nil && model.isBusy)
        }
    }

    private var invitation: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.tr("Be in the conversation."))
                .font(.heroTitle)
            Text(L10n.tr("Keep your thoughts, follow the transcript, and leave with a summary."))
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func recording(_ meeting: Meeting) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { meetings.selectedID = meeting.id } label: {
                Text(meeting.localizedDisplayTitle)
                    .font(.heroTitle)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .help(L10n.tr("Open note"))
            HStack(spacing: 8) {
                Circle().fill(.red).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(L10n.tr("Recording · %@", String(durationLabel(meetings.elapsed)))).monospacedDigit()
                Button(L10n.tr("Open beside your call")) { model.onShowNotetaker?(meeting.id) }
                    .buttonStyle(.link)
            }
            .foregroundStyle(.secondary)
        }
    }
}

private struct NotetakerSettings: View {
    @Bindable var model: AppModel

    var body: some View {
        Menu {
            Picker(L10n.tr("Transcription model"), selection: Binding(
                get: { model.selectedModel.id },
                set: { id in
                    if let speechModel = model.models.first(where: { $0.id == id }) { model.selectModel(speechModel) }
                }
            )) {
                ForEach(model.models) { speechModel in
                    Text(speechModel.localizedName + (model.isModelInstalled(speechModel) ? "" : L10n.tr(" · Download in Models")))
                        .tag(speechModel.id)
                        .disabled(!model.isModelInstalled(speechModel))
                }
            }
            .pickerStyle(.inline)
            .disabled(model.isBusy || !model.meetings.runs.isEmpty)
            Text(model.selectedModel.processingLocation.disclosure)
            Button(L10n.tr("Manage models…")) { model.selectedPage = .models }
            Divider()
            MicrophonePicker(model: model) { Text(L10n.tr("Microphone")) }
                .pickerStyle(.inline)
            Divider()
            NotesModelPicker(model: model)
                .pickerStyle(.inline)
                .disabled(!model.meetings.runs.isEmpty)
            NotesModelPicker(model: model, title: L10n.tr("Ask provider"), overrideSelection: \.askSelection)
                .pickerStyle(.inline)
            SummaryLanguagePicker(model: model)
                .pickerStyle(.menu)
            Button(L10n.tr("Configure and test notes models…")) { model.selectedPage = .models }
        } label: {
            Image(systemName: "gearshape")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .task { await model.meetings.refreshOllamaModels() }
        .help(L10n.tr("Transcription model, microphone and notes model"))
        .accessibilityLabel(L10n.tr("Notetaker settings"))
    }
}

private struct NoteRow: View {
    let meetings: MeetingModel
    let meeting: Meeting
    let onDelete: (UUID) -> Void

    var body: some View {
        DocumentRow(symbol: "doc.text.fill", color: .indigo, title: meeting.localizedDisplayTitle, date: meeting.createdAt) {
            meetings.selectedID = meeting.id
        } detail: {
            if let status {
                Text(status).foregroundStyle(meetings.capturingID == meeting.id ? .red : .secondary)
            } else if !meeting.snippet.isEmpty {
                Text(meeting.snippet).lineLimit(1)
            } else if canSummarize {
                Button(L10n.tr("Generate summary")) { meetings.generateNotes(meeting.id) }
                    .buttonStyle(.link)
            }
        }
        .contextMenu {
            Button(L10n.tr("Open")) { meetings.selectedID = meeting.id }
            Button(L10n.tr("Copy notes and transcript")) { meetings.copy(meeting.id) }
            Divider()
            Button(L10n.tr("Delete meeting…"), role: .destructive) { onDelete(meeting.id) }
                .disabled(meetings.isActive(meeting.id))
        }
    }

    private var status: String? {
        switch meetings.runs[meeting.id]?.phase {
        case .recording: L10n.tr("Recording")
        case .starting: L10n.tr("Starting")
        case .finishing: L10n.tr("Transcribing")
        case .findingSpeakers: L10n.tr("Finding speakers")
        case .generating: L10n.tr("Writing summary")
        case nil: nil
        }
    }

    private var canSummarize: Bool {
        meeting.summary == nil && meeting.hasContent && !meetings.isActive(meeting.id) && meetings.notesAvailability == .available
    }
}

extension Date {
    /// "Today" for today's notes, otherwise a short day such as "Oct 6".
    var noteDay: String {
        Calendar.current.isDateInToday(self) ? L10n.tr("Today")
            : formatted(Calendar.current.isDate(self, equalTo: .now, toGranularity: .year) ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }
}

private extension Meeting {
    func matches(_ query: String) -> Bool {
        let summaryText = summary.map { [$0.overview] + $0.keyPoints + $0.decisions + $0.actionItems.map(\.text) } ?? []
        return ([title, notes] + summaryText + segments.map(\.text)).contains { $0.localizedStandardContains(query) }
    }
}

extension AppModel {
    func startMeeting(for chosen: CalendarEvent? = nil, detectedCall: DetectedMeeting? = nil) async {
        let event = if let chosen { chosen } else if settings.useCalendar { await calendarEvents.current(excluding: settings.excludedCalendarIDs) } else { nil as CalendarEvent? }
        guard !isBusy, meetings.capturingID == nil else { return }
        let speechModel = selectedModel
        guard isModelInstalled(speechModel) else {
            selectedPage = .models
            statusMessage = L10n.tr("Download %@ in Models before starting meeting notes.", String(speechModel.localizedName))
            return
        }
        selectedPage = .meetings
        let callApp = settings.stopAfterCall ? MeetingDetector.sourceApp(for: detectedCall) : nil
        meetings.start(model: speechModel, language: settings.language == "auto" ? nil : settings.language,
                       vocabulary: vocabulary, replacements: settings.replacements(vocabulary), usesPhraseBooster: settings.usePhraseBooster,
                       silenceThreshold: settings.silenceThreshold, microphone: settings.microphone, event: event,
                       separateRoomVoices: settings.separateRoomVoices, callApp: callApp)
    }

    /// Starts a meeting and docks its card beside the call.
    func startNotetaker(for event: CalendarEvent? = nil, detectedCall: DetectedMeeting? = nil) {
        Task {
            await startMeeting(for: event, detectedCall: detectedCall)
            if let id = meetings.capturingID { onShowNotetaker?(id) } else { onShowDashboard?() }
        }
    }
}
