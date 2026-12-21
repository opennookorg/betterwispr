import AppKit
import BetterWisprCore
import SwiftUI

/// The tabs of the Settings window, in toolbar order.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, dictation, output, feedback, meetings, privacy, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: L10n.tr("Settings tab: General")
        case .dictation: L10n.tr("Settings tab: Dictation")
        case .output: L10n.tr("Settings tab: Output")
        case .feedback: L10n.tr("Settings tab: Feedback")
        case .meetings: L10n.tr("Settings tab: Meetings")
        case .privacy: L10n.tr("Settings tab: Privacy")
        case .about: L10n.tr("About")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .dictation: "mic"
        case .output: "doc.on.clipboard"
        case .feedback: "bell"
        case .meetings: "person.2"
        case .privacy: "hand.raised"
        case .about: "info.circle"
        }
    }
}

extension AppModel {
    /// Opens the Settings window, optionally on a tab and scrolled to one row (a `settingAnchor` id).
    func showSettings(_ tab: SettingsTab? = nil, focus: String? = nil, using openSettings: OpenSettingsAction) {
        if let tab { settingsTab = tab }
        settingsFocus = focus
        NSApplication.shared.activate(ignoringOtherApps: true)
        openSettings()
    }
}

/// The Settings window: one tab per group of settings, with a search field that finds a setting in any tab.
struct SettingsWindow: View {
    @Bindable var model: AppModel
    @State private var query = ""

    var body: some View {
        TabView(selection: $model.settingsTab) {
            ForEach(SettingsTab.allCases) { tab in
                SettingsPage(model: model, tab: tab, query: $query)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 520, idealHeight: 620)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshPermissions()
        }
    }
}

private struct SettingsPage: View {
    @Bindable var model: AppModel
    let tab: SettingsTab
    @Binding var query: String

    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            SettingsSearchField(text: $query)
                .frame(maxWidth: 300)
                .padding(.top, 12)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity)
                .background(.bar)
                .overlay(alignment: .bottom) { Divider() }
            if searching {
                SettingsSearchResults(query: query, open: open)
            } else {
                ScrollViewReader { proxy in
                    Group {
                        if tab == .about {
                            AboutView(updater: model.updater, shortcut: model.settings.primaryShortcut)
                        } else {
                            SettingsView(model: model, tab: tab)
                        }
                    }
                    .task(id: model.settingsFocus) { await reveal(with: proxy) }
                }
            }
        }
        .environment(\.settingsFocus, model.settingsFocus)
        .modifier(ThemedPage())
    }

    private func open(_ entry: SettingsEntry) {
        query = ""
        model.settingsFocus = entry.target
        model.settingsTab = entry.tab
    }

    /// Scrolls to the focused row when it belongs to this tab, then lets its tint fade.
    private func reveal(with proxy: ScrollViewProxy) async {
        guard let focus = model.settingsFocus,
              SettingsEntry.all.contains(where: { $0.target == focus && $0.tab == tab }) else { return }
        try? await Task.sleep(for: .milliseconds(250))
        withAnimation(.ui) { proxy.scrollTo(focus, anchor: .center) }
        try? await Task.sleep(for: .seconds(1.6))
        guard !Task.isCancelled, model.settingsFocus == focus else { return }
        model.settingsFocus = nil
    }
}

/// A search field that doesn't take the window's opening focus, so Settings opens on its rows instead of on an empty cursor.
private final class UnfocusedSearchField: NSSearchField {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, window.firstResponder === self.currentEditor() else { return }
            window.makeFirstResponder(nil)
        }
    }
}

/// A native search field; SwiftUI's searchable modifier would put it in the tab toolbar.
private struct SettingsSearchField: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = UnfocusedSearchField()
        field.placeholderString = L10n.tr("Search settings")
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

private struct SettingsSearchResults: View {
    let query: String
    let open: (SettingsEntry) -> Void

    var body: some View {
        let matches = SettingsEntry.matching(query)
        if matches.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            Form {
                Section {
                    ForEach(matches) { entry in
                        Button { open(entry) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: entry.tab.symbol)
                                    .foregroundStyle(.tint)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title)
                                    Text(entry.tab.title + " › " + entry.section)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                if entry.target != nil {
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(entry.tab.title + ", " + entry.section)
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

/// One searchable setting. `target` is the row to reveal: the setting itself, or the switch that shows it.
struct SettingsEntry: Identifiable {
    let id: String
    let tab: SettingsTab
    let section: String
    let title: String
    var detail = ""
    var revealedBy: String?

    var target: String? { tab == .about ? nil : revealedBy ?? id }

    static func matching(_ query: String) -> [SettingsEntry] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return all.filter { entry in
            let text = [entry.title, entry.detail, entry.section, entry.tab.title].joined(separator: " ")
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
    }

    // Titles and details reuse the strings the rows show, so search follows the interface language.
    static var all: [SettingsEntry] {
        let appearance = L10n.tr("Appearance"), startup = L10n.tr("Startup"), performance = L10n.tr("Performance")
        let shortcuts = L10n.tr("Shortcuts"), microphone = L10n.tr("Microphone"), language = L10n.tr("Language")
        let insert = L10n.tr("Insert text"), send = L10n.tr("Send after pasting"), sendKeys = L10n.tr("Send keys")
        let capsule = L10n.tr("Recording capsule"), sounds = L10n.tr("Sounds"), audio = L10n.tr("Other audio while you dictate")
        let detection = L10n.tr("Meeting detection"), calendar = L10n.tr("Calendar"), connected = L10n.tr("Connected apps")
        let permissions = L10n.tr("Permissions"), history = L10n.tr("History"), learning = L10n.tr("Learning"), updates = L10n.tr("Updates")
        let translation = L10n.tr("Translation"), anonymity = L10n.tr("Anonymous usage counts")
        return [
            SettingsEntry(id: "theme", tab: .general, section: appearance, title: L10n.tr("Theme"),
                          detail: [L10n.tr("System"), L10n.tr("Light", table: "Appearance"), L10n.tr("Cream"), L10n.tr("Dark")].joined(separator: " ")),
            SettingsEntry(id: "launchAtLogin", tab: .general, section: startup, title: L10n.tr("Open at login"), detail: L10n.tr("Have BetterWispr ready when your Mac starts.")),
            SettingsEntry(id: "showInDock", tab: .general, section: startup, title: L10n.tr("Show in Dock"), detail: L10n.tr("When off, use the menu bar to open BetterWispr. Your dictation shortcut still works.")),
            SettingsEntry(id: "unloadModel", tab: .general, section: performance, title: L10n.tr("Unload speech model when idle"), detail: L10n.tr("Frees memory between dictations. The next dictation loads the model again, so it can take a moment longer to finish.")),

            SettingsEntry(id: "shortcutDictation", tab: .dictation, section: shortcuts, title: L10n.tr("Dictation shortcuts"),
                          detail: [L10n.tr("Starts dictation from any app."), L10n.tr("Push to talk"), L10n.tr("Hands-free mode"), L10n.tr("Double-tap fn"), L10n.tr("Use the internal keyboard’s microphone key"), L10n.tr("Configure…")].joined(separator: " ")),
            SettingsEntry(id: "shortcutCancel", tab: .dictation, section: shortcuts, title: L10n.tr("Cancel shortcut"), detail: L10n.tr("Also cancels a dictation from any app. Esc always does.")),
            SettingsEntry(id: "shortcutSelectedText", tab: .dictation, section: shortcuts, title: L10n.tr("Clean up selected text"), detail: L10n.tr("Edits the text you select in any app with your cleanup provider from Style. English only.")),
            SettingsEntry(id: "shortcutFormat", tab: .dictation, section: shortcuts, title: L10n.tr("Dictate and format"), detail: L10n.tr("Dictates, then shapes the text for the app you’re in, such as an email or a chat message, with your cleanup provider from Style. English only.")),
            SettingsEntry(id: "microphone", tab: .dictation, section: microphone, title: L10n.tr("Input device"), detail: L10n.tr("Follows your Sound settings.") + L10n.tr(" Bluetooth headphones drop to call quality while recording.")),
            SettingsEntry(id: "inputSensitivity", tab: .dictation, section: microphone, title: L10n.tr("Input sensitivity"), detail: L10n.tr("Lower filters help quiet voices but let more background noise through.")),
            SettingsEntry(id: "dictationLimit", tab: .dictation, section: microphone, title: L10n.tr("Stop long dictations after"), detail: L10n.tr("Automatically finishes and transcribes a forgotten recording so it can’t run overnight.")),
            SettingsEntry(id: "language", tab: .dictation, section: language, title: L10n.tr("Spoken language"), detail: L10n.tr("A fixed language gives more consistent results.")),
            SettingsEntry(id: "dictationLanguages", tab: .dictation, section: language, title: L10n.tr("Dictation languages"), detail: L10n.tr("Automatic detection chooses only among these."), revealedBy: "language"),
            SettingsEntry(id: "chineseScript", tab: .dictation, section: language, title: L10n.tr("Chinese script"), detail: L10n.tr("Converts Chinese dictation to these characters."), revealedBy: "language"),
            SettingsEntry(id: "voiceCommands", tab: .dictation, section: language, title: L10n.tr("Voice commands"), detail: L10n.tr("Say “comma”, “new line”, “scratch that” and more.")),
            SettingsEntry(id: "translationLanguage", tab: .dictation, section: translation, title: L10n.tr("Translation language"), detail: L10n.tr("The language the menu bar and the capsule start from. Recognition stays in the spoken language.")),
            SettingsEntry(id: "voiceTranslationCommands", tab: .dictation, section: translation, title: L10n.tr("Voice translation commands"), detail: L10n.tr("Say a phrase such as “translate to French” while dictating to translate that dictation. Off by default. The phrase is left out of the translated text.")),

            SettingsEntry(id: "autoPaste", tab: .output, section: insert, title: L10n.tr("Paste into the active app"), detail: L10n.tr("Needs Accessibility. Otherwise, text is copied.")),
            SettingsEntry(id: "returnToStartingWindow", tab: .output, section: insert, title: L10n.tr("Return to starting window"), detail: L10n.tr("Brings back the app and window where you started dictating if you switched away, then pastes there. When off, switching away copies text for manual paste.")),
            SettingsEntry(id: "trailingSpace", tab: .output, section: insert, title: L10n.tr("Add a space after pasting"), detail: L10n.tr("So the next dictation doesn’t run into this one. Skipped after Chinese or Japanese.")),
            SettingsEntry(id: "copyToClipboard", tab: .output, section: insert, title: L10n.tr("Copy to clipboard"), detail: L10n.tr("Keep each dictation ready to paste again. When off, your clipboard is left as it was.")),
            SettingsEntry(id: "removeFinalPeriod", tab: .output, section: insert, title: L10n.tr("Remove final period"), detail: L10n.tr("Removes the final period in any language. Keeps periods inside the dictation, ellipses and other punctuation.")),
            SettingsEntry(id: "digits", tab: .output, section: insert, title: L10n.tr("Write numbers as digits"), detail: L10n.tr("“Two PRs for the ticket sixty-seven” becomes “2 PRs for the ticket 67”, in any language. Turn off to keep numbers as spoken words.")),
            SettingsEntry(id: "sendToClaude", tab: .output, section: send, title: L10n.tr("Send to Claude"), detail: L10n.tr("Press Return after pasting into Claude Desktop, or into Claude Code in the VS Code panel, Terminal or iTerm2. Elsewhere, text is only pasted. Hold Shift to paste only. Return also answers a Claude Code question, such as a permission prompt.")),
            SettingsEntry(id: "sendDelay", tab: .output, section: send, title: L10n.tr("Wait before sending"), detail: L10n.tr("The capsule counts down before the send key. Dictate again during it to add more, and the next dictation sends both, or click Don’t send."), revealedBy: "sendToClaude"),
            SettingsEntry(id: "sendKeys", tab: .output, section: sendKeys, title: sendKeys, detail: L10n.tr("Add App…")),

            SettingsEntry(id: "showCapsule", tab: .feedback, section: capsule, title: L10n.tr("Floating recording capsule"), detail: L10n.tr("A small voice control at the edge of your screen.")),
            SettingsEntry(id: "capsulePosition", tab: .feedback, section: capsule, title: L10n.tr("Capsule position"), detail: L10n.tr("Where the capsule rests: along the bottom or on the side of your screen. You can also right-click the capsule to move or hide it.")),
            SettingsEntry(id: "hideCapsule", tab: .feedback, section: capsule, title: L10n.tr("Hide capsule while dictating")),
            SettingsEntry(id: "liveText", tab: .feedback, section: capsule, title: L10n.tr("Show words as you speak"), detail: L10n.tr("Previews Parakeet’s recognition in the capsule while you record. The pasted text is still the full recognition.")),
            SettingsEntry(id: "noSpeech", tab: .feedback, section: capsule, title: L10n.tr("Tell me when no speech is heard")),
            SettingsEntry(id: "sounds", tab: .feedback, section: sounds, title: L10n.tr("Dictation sounds"), detail: L10n.tr("Soft cues when dictation starts listening, finishes, cancels or needs attention. Quiet during meeting capture.")),
            SettingsEntry(id: "soundVolume", tab: .feedback, section: sounds, title: L10n.tr("Sound volume"), revealedBy: "sounds"),
            SettingsEntry(id: "customSounds", tab: .feedback, section: sounds, title: L10n.tr("Customize sounds"), revealedBy: "sounds"),
            SettingsEntry(id: "musicMode", tab: .feedback, section: audio, title: L10n.tr("Music mode"), detail: L10n.tr("Volume while dictating") + " YouTube Music Spotify Music"),
            SettingsEntry(id: "musicModeVolume", tab: .feedback, section: audio, title: L10n.tr("Volume while dictating"), detail: L10n.tr("How loud other apps’ audio stays while you speak."), revealedBy: "musicMode"),
            SettingsEntry(id: "pauseMedia", tab: .feedback, section: audio, title: L10n.tr("Pause music while dictating"), detail: "Music Spotify", revealedBy: "musicMode"),
            SettingsEntry(id: "muteApps", tab: .feedback, section: audio, title: L10n.tr("Mute other apps while dictating")),

            SettingsEntry(id: "detectMeetings", tab: .meetings, section: detection, title: L10n.tr("Detect meetings"), detail: "Zoom Google Meet Teams Slack"),
            SettingsEntry(id: "stopAfterCall", tab: .meetings, section: detection, title: L10n.tr("Stop when the call ends"), detail: L10n.tr("Stop notes started during a recognized call after the call app releases its audio. You can keep recording from the meeting note.")),
            SettingsEntry(id: "meetingPromptPosition", tab: .meetings, section: detection, title: L10n.tr("Meeting prompt position"), revealedBy: "detectMeetings"),
            SettingsEntry(id: "closeMeetingPrompt", tab: .meetings, section: detection, title: L10n.tr("Close meeting prompt"), revealedBy: "detectMeetings"),
            SettingsEntry(id: "useCalendar", tab: .meetings, section: calendar, title: L10n.tr("Use Calendar"), detail: L10n.tr("A meeting note started during an event takes its title and the people invited.")),
            SettingsEntry(id: "addCalendarAccount", tab: .meetings, section: calendar, title: L10n.tr("Add a calendar account"), detail: "Google Outlook Exchange Yahoo iCloud", revealedBy: "useCalendar"),
            SettingsEntry(id: "mcpServer", tab: .meetings, section: connected, title: L10n.tr("Share meetings with AI apps"), detail: "MCP Claude Cursor"),

            SettingsEntry(id: "permissionMicrophone", tab: .privacy, section: permissions, title: L10n.tr("Microphone"), detail: L10n.tr("Needed to hear your voice.")),
            SettingsEntry(id: "permissionAccessibility", tab: .privacy, section: permissions, title: L10n.tr("Accessibility"), detail: L10n.tr("Needed for automatic paste, modifier-key shortcuts and cleaning up selected text.")),
            SettingsEntry(id: "permissionCalendar", tab: .privacy, section: permissions, title: L10n.tr("Calendar"), detail: L10n.tr("Optional. Turns on Use Calendar for meeting notes.")),
            SettingsEntry(id: "saveHistory", tab: .privacy, section: history, title: L10n.tr("Save dictation history")),
            SettingsEntry(id: "keepHistory", tab: .privacy, section: history, title: L10n.tr("Keep history"), revealedBy: "saveHistory"),
            SettingsEntry(id: "cleanNow", tab: .privacy, section: history, title: L10n.tr("Clean now"), detail: L10n.tr("Delete every saved dictation right away")),
            SettingsEntry(id: "learnCorrections", tab: .privacy, section: learning, title: L10n.tr("Learn from my corrections"), detail: L10n.tr("Words you fix in History, or in the text field within 30 seconds of a paste, are added to Vocabulary. With Medium cleanup, each English fix and a few words around it are first reviewed by the selected notes model.")),
            SettingsEntry(id: "notifyLearned", tab: .privacy, section: learning, title: L10n.tr("Notify when a word is learned"), revealedBy: "learnCorrections"),
            SettingsEntry(id: "writingExamples", tab: .privacy, section: learning, title: L10n.tr("Writing examples"), detail: L10n.tr("Forget")),
            SettingsEntry(id: "telemetry", tab: .privacy, section: anonymity, title: L10n.tr("Share anonymous usage data"), detail: L10n.tr("Counts, never content: app and macOS version, chip type, how long and how many words each dictation had, its speech model, whether formatting ran, whether transcription failed, models added or removed, when meeting notes start and stop, onboarding steps reached, and which settings you change, as the setting name and chosen option.")),

            SettingsEntry(id: "automaticUpdates", tab: .about, section: updates, title: L10n.tr("Check for updates automatically"), detail: L10n.tr("Check for Updates…")),
            SettingsEntry(id: "automaticInstall", tab: .about, section: updates, title: L10n.tr("Download and install automatically")),
            SettingsEntry(id: "changelog", tab: .about, section: L10n.tr("Open Source"), title: L10n.tr("Changelog"), detail: L10n.tr("What’s New")),
        ]
    }
}
