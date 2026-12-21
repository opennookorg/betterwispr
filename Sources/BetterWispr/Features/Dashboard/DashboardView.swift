import BetterWisprCore
import SwiftUI

enum AppPage: String, CaseIterable, Identifiable {
    case overview, history, transcribe, meetings, insights, models, style, vocabulary

    static let sections: [(title: String?, pages: [AppPage])] = [
        (nil, [.overview, .history, .transcribe, .meetings, .insights]),
        (L10n.tr("Personalize"), [.models, .style, .vocabulary]),
    ]

    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: L10n.tr("Home")
        case .meetings: L10n.tr("Notetaker")
        case .insights: L10n.tr("Insights")
        case .transcribe: L10n.tr("Transcribe")
        case .history: L10n.tr("History")
        case .models: L10n.tr("Models")
        case .vocabulary: L10n.tr("Vocabulary")
        case .style: L10n.tr("Style")
        }
    }
    var symbol: String {
        switch self {
        case .overview: "house"
        case .insights: "chart.bar"
        case .meetings: "note.text"
        case .transcribe: "waveform"
        case .history: "clock"
        case .models: "cpu"
        case .vocabulary: "character.book.closed"
        case .style: "textformat"
        }
    }
}

struct DashboardView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<AppPage?>(
                get: { model.selectedPage },
                set: { if let page = $0 { model.selectedPage = page } }
            )) {
                ForEach(AppPage.sections, id: \.pages) { section in
                    Section {
                        ForEach(section.pages) { page in
                            Label {
                                Text(page.title)
                            } icon: {
                                Image(systemName: page.symbol).foregroundStyle(.tint)
                            }
                            .tag(page)
                        }
                    } header: {
                        if let title = section.title { Text(title) }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SidebarSettingsButton { model.showSettings(using: openSettings) }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } detail: {
            ZStack {
                page
                    .id(model.selectedPage)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 8)),
                        removal: .opacity
                    ))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.ui, value: model.selectedPage)
            .modifier(MainPage())
            .navigationTitle(model.selectedPage.title)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    DictationStatus(model: model)
                    DictationButton(model: model)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !model.statusMessage.isEmpty { statusBar }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 760, minHeight: 520)
        .onExitCommand {
            if model.isBusy { model.cancelRecording() }
        }
        .onAppear {
            model.onShowDashboard = { [openWindow] in
                openWindow(id: "dashboard")
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
        }
    }

    @ViewBuilder private var page: some View {
        switch model.selectedPage {
        case .overview: HomeView(model: model)
        case .insights: InsightsView(history: model.history, savesHistory: model.settings.saveHistory)
        case .meetings: NotetakerPage(model: model)
        case .transcribe: TranscribeView(model: model)
        case .history: HistoryView(model: model)
        case .models: ModelsView(model: model)
        case .vocabulary: VocabularyView(model: model)
        case .style: StyleView(model: model)
        }
    }

    private var statusBar: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: model.failure != nil ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(model.failure != nil ? Color.red : Color.secondary)
            Text(model.statusMessage)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

/// Meeting notes and the calendar they come from, switched from the toolbar.
private struct NotetakerPage: View {
    @Bindable var model: AppModel

    var body: some View {
        Group {
            if model.meetingsShowsCalendar {
                CalendarView(model: model)
            } else {
                MeetingsView(model: model)
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker(L10n.tr("Notetaker"), selection: $model.meetingsShowsCalendar) {
                    Text(L10n.tr("Notes")).tag(false)
                    Text(L10n.tr("Calendar")).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
    }
}

/// What dictation is doing and which speech model it uses, at a glance in the toolbar.
private struct DictationStatus: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(title)
            Text(verbatim: "·").accessibilityHidden(true)
            Text(model.selectedModel.localizedName)
                .lineLimit(1)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
        .animation(.ui, value: model.phase)
    }

    private var title: String {
        switch model.phase {
        case .recording: L10n.tr("Listening…")
        case .transcribing, .sending: L10n.tr("Transcribing…")
        case .preparing: L10n.tr("Preparing…")
        case .asking: L10n.tr("Waiting for your answer…")
        case .translationFailed: L10n.tr("Couldn’t translate dictation")
        case .idle, .failed, .unpasted, .cancelled, .completed: L10n.tr("Ready")
        }
    }

    private var color: Color {
        switch model.phase {
        case .recording: .red
        case .transcribing, .sending, .preparing, .asking: .orange
        case .translationFailed: .red
        case .idle, .failed, .unpasted, .cancelled, .completed: .green
        }
    }
}

private struct DictationButton: View {
    let model: AppModel

    var body: some View {
        let recording = model.phase == .recording
        Button { model.toggleRecording() } label: {
            Label(recording ? L10n.tr("Finish Dictation") : L10n.tr("Start Dictation"),
                  systemImage: recording ? "stop.fill" : "mic.fill")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.borderedProminent)
        .tint(recording ? .red : .accentColor)
        .disabled(model.phase == .preparing || model.phase == .transcribing)
        .help(model.settings.shortcut.displayName)
    }
}

private struct SidebarSettingsButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Label {
                Text(L10n.tr("Settings…"))
            } icon: {
                Image(systemName: "gearshape").foregroundStyle(.tint)
            }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(hovering ? 0.07 : 0), in: .rect(cornerRadius: 6, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .onHover { hovering = $0 }
        .animation(.ui, value: hovering)
        .help(L10n.tr("Settings…") + " ⌘,")
    }
}
