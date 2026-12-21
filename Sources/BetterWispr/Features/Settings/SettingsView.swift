import AppKit
import BetterWisprCore
import Carbon.HIToolbox
import SwiftUI

/// The rows of one Settings window tab, laid out as a grouped form.
struct SettingsView: View {
    @Bindable var model: AppModel
    let tab: SettingsTab
    @State private var permissionCheck = 0
    @State private var terminals: [ScriptableTerminal] = []
    @State private var pendingRetention: HistoryRetention?
    @State private var pendingCleanAll = false
    @State private var choosesDictationLanguages = false
    @State private var showsVoiceCommands = false

    static let voiceCommands = [
        ("“comma”, “question mark”, “full stop”", ", ? ."),
        ("“add a period”, “add a colon”", ". :"),
        ("“new line”, “new paragraph”", L10n.tr("Line breaks")),
        ("“scratch that”, “sorry, remove that”", L10n.tr("Deletes the last sentence")),
        ("“at the rate KV”, “at sign KV”", "@KV"),
        ("“write an email to Sam saying …, best regards, Kartik”", L10n.tr("Hi Sam, body and sign-off")),
    ]

    private var styleExamplesCaption: String {
        guard let examples = model.styleExamples else { return L10n.tr("Your saved writing examples couldn’t be read, so they’re left untouched and no new ones are kept.") }
        return examples.count == 1 ? L10n.tr("1 example learned.") : L10n.tr("%d examples learned.", examples.count)
    }

    private var styleExamplesInfo: String? {
        guard model.styleExamples != nil else { return nil }
        return model.settings.saveHistory
            ? L10n.tr("When you edit text from Dictate and format, your version is kept on this Mac and guides later formatting in that kind of app.")
            : L10n.tr("New examples are kept only while Save dictation history is on.")
    }

    var body: some View {
        Form {
            switch tab {
            case .general: general
            case .dictation: dictation
            case .output: output
            case .feedback: feedback
            case .meetings: meetings
            case .privacy: privacy
            case .about: EmptyView()
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .environment(\.inSettingsForm, true)
        .animation(.ui, value: model.microphoneGranted)
        .animation(.ui, value: model.accessibilityGranted)
        .animation(.ui, value: model.calendarGranted)
        .animation(.ui, value: model.settings.useCalendar)
        .animation(.ui, value: model.calendarAccounts)
        .alert(L10n.tr("Delete older dictations?"), isPresented: Binding(get: { pendingRetention != nil }, set: { if !$0 { pendingRetention = nil } }),
               presenting: pendingRetention) { retention in
            Button(L10n.tr("Delete"), role: .destructive) { model.setHistoryRetention(retention) }
            Button(L10n.tr("Cancel"), role: .cancel) {}
        } message: { retention in
            let count = model.historyRemoved(by: retention)
            Text(L10n.tr("%ld dictations will be deleted from this Mac. Usage totals and Insights will shrink, because they count saved dictations. This can’t be undone.", count))
        }
        .alert(L10n.tr("Delete all dictations?"), isPresented: $pendingCleanAll) {
            Button(L10n.tr("Clean now"), role: .destructive) { model.deleteAllHistory() }
            Button(L10n.tr("Cancel"), role: .cancel) {}
        } message: {
            Text(model.cleanAllHistoryMessage)
        }
        .sheet(isPresented: $showsVoiceCommands) { VoiceCommandsSheet(commands: Self.voiceCommands) }
    }

    // MARK: General

    @ViewBuilder private var general: some View {
        SettingsSection(L10n.tr("Appearance")) {
            SettingRow(L10n.tr("Theme")) {
                Picker(L10n.tr("Theme"), selection: setting(\.theme)) {
                    Text(L10n.tr("System")).tag(AppTheme.system)
                    Text(L10n.tr("Light", table: "Appearance")).tag(AppTheme.light)
                    Text(L10n.tr("Cream")).tag(AppTheme.cream)
                    Text(L10n.tr("Dark")).tag(AppTheme.dark)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            .settingAnchor("theme")
        }

        SettingsSection(L10n.tr("Startup")) {
            SettingToggle(L10n.tr("Open at login"), caption: L10n.tr("Have BetterWispr ready when your Mac starts."), isOn: setting(\.launchAtLogin))
                .settingAnchor("launchAtLogin")
            SettingToggle(L10n.tr("Show in Dock"), caption: L10n.tr("When off, use the menu bar to open BetterWispr. Your dictation shortcut still works."), isOn: setting(\.showInDock))
                .settingAnchor("showInDock")
        }

        SettingsSection(L10n.tr("Performance")) {
            SettingRow(L10n.tr("Unload speech model when idle"), info: L10n.tr("Frees memory between dictations. The next dictation loads the model again, so it can take a moment longer to finish.")) {
                Picker(L10n.tr("Unload speech model when idle"), selection: Binding(
                    get: { model.settings.unloadModelWhenIdle },
                    set: { model.settings.unloadModelWhenIdle = $0; model.saveSettings(); model.scheduleIdleUnload() }
                )) {
                    Text(L10n.tr("Never")).tag(ModelIdleUnload.never)
                    Text(L10n.tr("After 5 minutes")).tag(ModelIdleUnload.fiveMinutes)
                    Text(L10n.tr("After 15 minutes")).tag(ModelIdleUnload.fifteenMinutes)
                    Text(L10n.tr("After 1 hour")).tag(ModelIdleUnload.oneHour)
                }
                .labelsHidden()
                .fixedSize()
            }
            .settingAnchor("unloadModel")
        }
    }

    // MARK: Dictation

    @ViewBuilder private var dictation: some View {
        SettingsSection(L10n.tr("Shortcuts")) {
            ShortcutRecorder(model: model, kind: .dictation).settingAnchor("shortcutDictation")
            ShortcutRecorder(model: model, kind: .cancel).settingAnchor("shortcutCancel")
            ShortcutRecorder(model: model, kind: .selectedText).settingAnchor("shortcutSelectedText")
            ShortcutRecorder(model: model, kind: .format).settingAnchor("shortcutFormat")
            SettingRow(L10n.tr("Behavior"), caption: behaviorCaption) {
                Picker(L10n.tr("Behavior"), selection: setting(\.dictationMode)) {
                    Text(L10n.tr("Hold or tap")).tag(DictationMode.hold)
                    Text(L10n.tr("Hold only")).tag(DictationMode.holdOnly)
                    Text(L10n.tr("Press to toggle")).tag(DictationMode.toggle)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(model.isBusy)
            }
            .settingAnchor("behavior")
        }

        SettingsSection(L10n.tr("Microphone")) {
            SettingRow(L10n.tr("Input device"),
                       caption: model.settings.microphone == nil ? L10n.tr("Follows your Sound settings.") : L10n.tr("Used whenever it’s connected."),
                       info: L10n.tr(" Bluetooth headphones drop to call quality while recording.").trimmingCharacters(in: .whitespaces)) {
                MicrophonePicker(model: model) { Text(L10n.tr("Microphone")) }
                    .labelsHidden()
                    .frame(maxWidth: 240)
            }
            .settingAnchor("microphone")
            SettingRow(L10n.tr("Input sensitivity"), info: L10n.tr("Lower filters help quiet voices but let more background noise through.")) {
                Picker(L10n.tr("Input sensitivity"), selection: setting(\.silenceThreshold)) {
                    Text(L10n.tr("Standard")).tag(Float(0.002))
                    Text(L10n.tr("Quiet voice")).tag(Float(0.0005))
                    Text(L10n.tr("No filter")).tag(Float(0))
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(model.isBusy)
            }
            .settingAnchor("inputSensitivity")
        }

        SettingsSection(L10n.tr("Language")) {
            SettingRow(L10n.tr("Spoken language"), caption: L10n.tr("A fixed language gives more consistent results.")) {
                Picker(L10n.tr("Spoken language"), selection: setting(\.language)) {
                    Text(model.selectedModel.usesSystemLanguageWhenAutomatic ? L10n.tr("System language") : L10n.tr("Detect automatically")).tag("auto")
                    ForEach(languageChoices, id: \.code) { Text($0.name).tag($0.code) }
                }
                .labelsHidden()
                .fixedSize()
            }
            .settingAnchor("language")
            if [.whisperKit, .parakeet].contains(model.selectedModel.engine) && model.settings.language == "auto" {
                SettingRow(L10n.tr("Dictation languages"), caption: L10n.tr("Automatic detection chooses only among these.")) {
                    Button(dictationLanguagesLabel) { choosesDictationLanguages = true }
                        .fixedSize()
                        .accessibilityLabel(L10n.tr("Dictation languages"))
                        .accessibilityValue(dictationLanguagesLabel)
                        .popover(isPresented: $choosesDictationLanguages, arrowEdge: .bottom) {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 6) {
                                    Toggle(L10n.tr("All languages"), isOn: Binding(
                                        get: { dictationLanguageNames.isEmpty },
                                        set: { if $0 { setting(\.dictationLanguages).wrappedValue = [] } }
                                    ))
                                    Divider()
                                    ForEach(languageChoices, id: \.code) { Toggle($0.name, isOn: dictates($0.code)) }
                                }
                                .toggleStyle(.checkbox)
                                .padding(12)
                            }
                            .frame(width: 220)
                            .frame(maxHeight: 360)
                        }
                }
                .settingChild()
            }
            if showsChineseScript {
                SettingRow(L10n.tr("Chinese script"), caption: L10n.tr("Converts Chinese dictation to these characters.")) {
                    Picker(L10n.tr("Chinese script"), selection: setting(\.chineseScript)) {
                        Text(L10n.tr("As recognized")).tag(ChineseScript?.none)
                        Text(L10n.tr("Simplified")).tag(ChineseScript?.some(.simplified))
                        Text(L10n.tr("Traditional")).tag(ChineseScript?.some(.traditional))
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SettingRow(L10n.tr("Voice commands"), caption: L10n.tr("Say “comma”, “new line”, “scratch that” and more.")) {
                Button(L10n.tr("Show List…")) { showsVoiceCommands = true }
            }
            .settingAnchor("voiceCommands")
        }

        SettingsSection(L10n.tr("Translation")) {
            SettingRow(L10n.tr("Translation language"),
                       caption: L10n.tr("The language the menu bar and the capsule start from. Recognition stays in the spoken language.")) {
                Picker(L10n.tr("Translation language"), selection: setting(\.preferredTranslationLanguage)) {
                    ForEach(TranslationLanguageChoices.sortedLanguages, id: \.self) {
                        Text(TranslationLanguageChoices.name(for: $0)).tag($0)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            .settingAnchor("translationLanguage")
            SettingToggle(L10n.tr("Voice translation commands"),
                          info: L10n.tr("Say a phrase such as “translate to French” while dictating to translate that dictation. Off by default. The phrase is left out of the translated text."),
                          isOn: Binding(get: { model.settings.voiceTranslationCommands }, set: { model.setVoiceTranslationCommands($0) }))
                .settingAnchor("voiceTranslationCommands")
        } footer: {
            Text(L10n.tr("Translation runs once, on the finished text, with the translation provider in Models. A remote provider receives the finished dictation text after you approve sending it."))
        }
    }

    // MARK: Output

    @ViewBuilder private var output: some View {
        SettingsSection(L10n.tr("Insert text")) {
            SettingToggle(L10n.tr("Paste into the active app"), caption: L10n.tr("Needs Accessibility. Otherwise, text is copied."), isOn: setting(\.autoPaste))
                .settingAnchor("autoPaste")
            SettingToggle(L10n.tr("Return to starting window"), info: L10n.tr("Brings back the app and window where you started dictating if you switched away, then pastes there. When off, switching away copies text for manual paste."), isOn: setting(\.returnToStartingWindow))
                .disabled(!model.settings.autoPaste)
                .settingChild()
                .settingAnchor("returnToStartingWindow")
            SettingToggle(L10n.tr("Add a space after pasting"), info: L10n.tr("So the next dictation doesn’t run into this one. Skipped after Chinese or Japanese."), isOn: setting(\.appendTrailingSpace))
                .disabled(!model.settings.autoPaste)
                .settingChild()
                .settingAnchor("trailingSpace")
            SettingToggle(L10n.tr("Copy to clipboard"), caption: L10n.tr("Keep each dictation ready to paste again. When off, your clipboard is left as it was."), isOn: setting(\.copyToClipboard))
                .settingAnchor("copyToClipboard")
            SettingToggle(L10n.tr("Write numbers as digits"), info: L10n.tr("“Two PRs for the ticket sixty-seven” becomes “2 PRs for the ticket 67”, in any language. Turn off to keep numbers as spoken words."), isOn: setting(\.writesNumbersAsDigits))
                .settingAnchor("digits")
            SettingToggle(L10n.tr("Remove final period"), caption: L10n.tr("Removes the final period in any language. Keeps periods inside the dictation, ellipses and other punctuation."), isOn: setting(\.removeFinalPeriod))
                .settingAnchor("removeFinalPeriod")
        }

        SettingsSection(L10n.tr("Send after pasting")) {
            SettingToggle(L10n.tr("Send to Claude"), caption: L10n.tr("Presses Return after pasting into Claude Desktop or Claude Code."),
                          info: L10n.tr("Press Return after pasting into Claude Desktop, or into Claude Code in the VS Code panel, Terminal or iTerm2. Elsewhere, text is only pasted. Hold Shift to paste only. Return also answers a Claude Code question, such as a permission prompt."),
                          isOn: sendToClaude)
                .task(id: permissionCheck) { await loadTerminals() }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { _ in permissionCheck += 1 }
                .settingAnchor("sendToClaude")
            if model.settings.sendToClaude {
                ForEach(terminals, id: \.bundleID) { terminal in
                    SettingRow(terminal.name, caption: terminal.allowed ? L10n.tr("Allowed to tell BetterWispr which tab is in front.") : L10n.tr("BetterWispr asks %@ which tab is in front, to send only where Claude Code runs. Open %@ to allow it.", String(terminal.name), String(terminal.name))) {
                        if terminal.allowed {
                            Label(L10n.tr("Allowed"), systemImage: "checkmark.circle.fill")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .symbolRenderingMode(.multicolor)
                        } else {
                            Button(L10n.tr("Allow…")) { Task { await ClaudePrompt.requestTerminalPermission(); permissionCheck += 1 } }
                                .disabled(!terminal.isOpen)
                        }
                    }
                    .settingChild()
                }
            }
            if model.settings.sendsAfterPaste {
                SettingRow(L10n.tr("Wait before sending"), info: L10n.tr("The capsule counts down before the send key. Dictate again during it to add more, and the next dictation sends both, or click Don’t send.")) {
                    Picker(L10n.tr("Wait before sending"), selection: setting(\.sendDelayMilliseconds)) {
                        ForEach(ClaudePrompt.delayChoices, id: \.self) { milliseconds in
                            let label = milliseconds < 1_000 ? L10n.tr("%@ ms", String(milliseconds)) : L10n.tr("%ld seconds", milliseconds / 1_000)
                            Text(milliseconds == ClaudePrompt.defaultDelay ? L10n.tr("%@ (default)", String(label)) : label)
                                .tag(milliseconds == ClaudePrompt.defaultDelay ? Int?.none : Optional(milliseconds))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .settingAnchor("sendDelay")
            }
        }

        SendKeysSection(model: model)
    }

    // MARK: Feedback

    @ViewBuilder private var feedback: some View {
        SettingsSection(L10n.tr("Recording capsule")) {
            SettingToggle(L10n.tr("Floating recording capsule"), caption: L10n.tr("A small voice control at the bottom of your screen."), isOn: setting(\.showCapsule))
                .settingAnchor("showCapsule")
            SettingRow(L10n.tr("Capsule position"), caption: L10n.tr("Where the capsule rests: along the bottom or on the side of your screen. You can also right-click the capsule to move or hide it.")) {
                CapsulePlacementControl(placement: setting(\.capsulePlacement))
            }
            .settingAnchor("capsulePosition")
            SettingToggle(L10n.tr("Hide capsule while dictating"), info: L10n.tr("Keeps the capsule out of sight while you speak and while text is transcribed. Errors, Undo and the warning before a long dictation stops still appear. The menu bar icon turns into a microphone while you speak."), isOn: setting(\.hideCapsuleWhileDictating))
                .settingAnchor("hideCapsule")
            SettingToggle(L10n.tr("Show words as you speak"), info: L10n.tr("Previews Parakeet’s recognition in the capsule while you record. The pasted text is still the full recognition."), isOn: setting(\.showLiveText))
                .disabled(model.settings.hideCapsuleWhileDictating)
                .settingAnchor("liveText")
            SettingToggle(L10n.tr("Tell me when no speech is heard"), info: L10n.tr("Shows “No speech heard.” with a sound when a dictation ends without words. When off, it closes quietly."), isOn: setting(\.showNoSpeechNotice))
                .settingAnchor("noSpeech")
        }

        SettingsSection(L10n.tr("Sounds")) {
            SettingToggle(L10n.tr("Dictation sounds"), info: L10n.tr("Soft cues when dictation starts listening, finishes, cancels or needs attention. Quiet during meeting capture."), isOn: setting(\.soundEffects))
                .settingAnchor("sounds")
            if model.settings.soundEffects {
                SettingRow(L10n.tr("Sound volume")) {
                    Slider(value: setting(\.soundVolume), in: AppSettings.soundVolumeRange) {
                        Text(L10n.tr("Sound volume"))
                    } onEditingChanged: { editing in
                        if !editing { model.playFeedback(.started) }
                    }
                    .labelsHidden()
                    .frame(width: 160)
                }
                .settingChild()
                DisclosureGroup(L10n.tr("Customize sounds")) {
                    ForEach(DictationSound.allCases, id: \.self) { cue in
                        let overridden = cue.url(in: DictationSound.overrideDirectory) != nil
                        SettingRow(L10n.tr("%@ sound", String(cue.title)), caption: overridden ? L10n.tr("Plays %@.wav from your SoundOverrides folder instead.", String(cue.rawValue)) : nil) {
                            Picker(L10n.tr("%@ sound", String(cue.title)), selection: sound(cue)) {
                                ForEach(DictationSound.systemSoundNames, id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            .disabled(overridden)
                        }
                    }
                }
                .settingChild()
            }
        }

        SettingsSection(L10n.tr("Other audio while you dictate")) {
            SettingToggle(L10n.tr("Music mode"), info: L10n.tr("Lowers other apps’ audio, such as YouTube Music, Spotify and Music, while you speak, then brings it back up. Replaces Pause music and Mute other apps while on; during a call it pauses or mutes them the way those settings did. Nothing is lowered during a meeting recording. On in a new workspace, and off in one saved before Music mode existed, so an upgrade keeps the music setting you had. On macOS 14.2 and later it lowers every app, and macOS asks to use system audio the first time it runs; before that, only Music and Spotify are lowered."), isOn: musicModeWhileDictating)
                .settingAnchor("musicMode")
            if model.settings.musicModeWhileDictating {
                SettingRow(L10n.tr("Volume while dictating"), caption: L10n.tr("How loud other apps’ audio stays while you speak.")) {
                    HStack(spacing: 10) {
                        Slider(value: setting(\.musicModeVolumeLevel), in: AppSettings.musicModeVolumeRange, step: 0.05) {
                            Text(L10n.tr("Volume while dictating"))
                        }
                        .labelsHidden()
                        .frame(width: 140)
                        Text(model.settings.musicModeVolumeLevel, format: .percent.precision(.fractionLength(0)))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 38, alignment: .trailing)
                    }
                }
                .settingChild()
            }
            SettingToggle(L10n.tr("Pause music while dictating"), caption: model.settings.musicModeWhileDictating
                              ? L10n.tr("Music mode replaces this. Turn it off to use it instead.")
                              : L10n.tr("Pauses Music and Spotify while you speak, then resumes them. On by default. macOS asks for permission for each of these apps that is open when BetterWispr starts or when you turn this on."), isOn: pauseMediaWhileDictating)
                .disabled(model.settings.musicModeWhileDictating)
                .settingAnchor("pauseMedia")
            if #available(macOS 14.2, *) {
                SettingToggle(L10n.tr("Mute other apps while dictating"), caption: model.settings.musicModeWhileDictating
                                  ? L10n.tr("Music mode replaces this. Turn it off to use it instead.")
                                  : L10n.tr("Silences other apps, such as a video in your browser, while you speak. Videos keep playing silently, and your volume and mute settings don’t change. Nothing is muted if meeting notes are recording, or if a browser or a known call app such as Zoom, Teams or FaceTime is using the microphone when you start. Any other call goes silent while you speak. On by default. macOS asks to use system audio the first time it mutes. Whether other apps come back on their own if BetterWispr crashes during a dictation hasn’t been tested."), isOn: muteOtherAppsWhileDictating)
                    .disabled(model.settings.musicModeWhileDictating)
                    .settingAnchor("muteApps")
            }
        }
    }

    // MARK: Meetings

    @ViewBuilder private var meetings: some View {
        SettingsSection(L10n.tr("Meeting detection")) {
            SettingToggle(L10n.tr("Detect meetings"), info: L10n.tr("Offer the notetaker when Zoom, Google Meet, Teams, a Slack huddle or another call starts using the microphone. Calls in a browser need Accessibility."), isOn: setting(\.detectMeetings))
                .settingAnchor("detectMeetings")
            SettingToggle(L10n.tr("Stop when the call ends"), caption: L10n.tr("Stop notes started during a recognized call after the call app releases its audio. You can keep recording from the meeting note."), isOn: setting(\.stopAfterCall))
                .settingAnchor("stopAfterCall")
            if model.settings.detectMeetings {
                SettingRow(L10n.tr("Meeting prompt position"), info: L10n.tr("Where “Meeting detected” appears, on the screen showing the call. At the top it sits below the menu bar and camera.")) {
                    Picker(L10n.tr("Meeting prompt position"), selection: setting(\.meetingPromptPosition)) {
                        Text(L10n.tr("Top center")).tag(MeetingPromptPosition.top)
                        Text(L10n.tr("Bottom center")).tag(MeetingPromptPosition.bottom)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .settingChild()
                SettingRow(L10n.tr("Close meeting prompt"), info: L10n.tr("A countdown shows beside Start notetaker. When it ends, nothing is recorded and the prompt doesn’t return until that call ends.")) {
                    Picker(L10n.tr("Close meeting prompt"), selection: setting(\.meetingPromptTimeout)) {
                        Text(L10n.tr("After 15 seconds")).tag(MeetingPromptTimeout.fifteenSeconds)
                        Text(L10n.tr("After 30 seconds")).tag(MeetingPromptTimeout.thirtySeconds)
                        Text(L10n.tr("After 60 seconds")).tag(MeetingPromptTimeout.sixtySeconds)
                        Text(L10n.tr("Never")).tag(MeetingPromptTimeout.never)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .settingChild()
            }
        }

        SettingsSection(L10n.tr("Calendar")) {
            SettingToggle(L10n.tr("Use Calendar"), caption: model.settings.useCalendar && !model.calendarGranted
                              ? L10n.tr("Waiting for Calendar access. Choose Allow… for Calendar under Permissions.")
                              : L10n.tr("A meeting note started during an event takes its title and the people invited."),
                          isOn: Binding(get: { model.settings.useCalendar }, set: { model.useCalendar($0) }))
                .settingAnchor("useCalendar")
            if model.settings.useCalendar, model.calendarGranted {
                ForEach(model.calendarAccounts) { account in
                    Text(account.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                        .accessibilityAddTraits(.isHeader)
                        .settingChild()
                    ForEach(account.calendars) { calendar in
                        SettingToggle(calendar.title, isOn: includes(calendar))
                            .settingChild()
                    }
                }
                SettingRow(L10n.tr("Add a calendar account"), info: L10n.tr("Opens Internet Accounts in System Settings, where you sign in to Google, Outlook, Exchange, Yahoo or iCloud. The calendars appear here once this Mac syncs them. For Outlook, choose Microsoft Exchange.")) {
                    Button(L10n.tr("Add Account…"), action: model.addCalendarAccount)
                }
                .settingAnchor("addCalendarAccount")
            }
        } footer: {
            Text(L10n.tr("Reads the accounts in the Calendar app on this Mac, including shared and subscribed calendars, and works offline. The event title and invitees go to your notes model with the transcript."))
        }

        ConnectedAppsSection(model: model)
    }

    // MARK: Privacy

    @ViewBuilder private var privacy: some View {
        SettingsSection(L10n.tr("Permissions")) {
            PermissionStatusRow(title: L10n.tr("Microphone"), caption: L10n.tr("Needed to hear your voice."), granted: model.microphoneGranted, action: model.requestMicrophone)
                .settingAnchor("permissionMicrophone")
            PermissionStatusRow(title: L10n.tr("Accessibility"), caption: L10n.tr("Needed for automatic paste, modifier-key shortcuts and cleaning up selected text."), granted: model.accessibilityGranted, action: model.requestAccessibility, openSettings: model.openAccessibilitySettings)
                .settingAnchor("permissionAccessibility")
            PermissionStatusRow(title: L10n.tr("Calendar"), caption: L10n.tr("Optional. Turns on Use Calendar for meeting notes."), granted: model.calendarGranted) { model.useCalendar(true) }
                .settingAnchor("permissionCalendar")
        } footer: {
            Label(L10n.tr("Built-in models process speech on this Mac. A selected API connection sends audio to its endpoint. Codex subscription transcription sends audio directly to ChatGPT through an unofficial endpoint. Temporary recordings are removed after processing; external providers control their own retention."), systemImage: "lock.shield")
        }

        SettingsSection(L10n.tr("Anonymous usage counts")) {
            SettingToggle(L10n.tr("Share anonymous usage data"), caption: L10n.tr("Counts, never content: app and macOS version, chip type, how long and how many words each dictation had, its speech model, whether formatting ran, whether transcription failed, models added or removed, when meeting notes start and stop, onboarding steps reached, and which settings you change, as the setting name and chosen option."), isOn: setting(\.telemetryEnabled))
                .settingAnchor("telemetry")
        } footer: {
            Text(L10n.tr("Never sent: recordings, transcripts, clipboard contents, window titles, file paths, meeting content, prompts or API keys. A random install ID in your Keychain stands in for an account and is replaced when you turn this off. Turning this off stops every send at once and deletes queued events; unsent events otherwise stay on this Mac, at most 500."))
        }

        SettingsSection(L10n.tr("History")) {
            SettingToggle(L10n.tr("Save dictation history"),
                          info: model.settings.saveHistory ? L10n.tr("Keep text on this Mac so you can find and reuse it, and the audio of dictations that couldn’t be transcribed. Turning this off deletes that audio.") : L10n.tr("New dictations aren’t saved and no audio is kept. Dictations already saved stay, and Keep history deletes nothing while this is off."),
                          isOn: setting(\.saveHistory))
                .settingAnchor("saveHistory")
            if model.settings.saveHistory {
                SettingRow(L10n.tr("Keep history"), info: L10n.tr("Older dictations are deleted from this Mac when BetterWispr opens and after each dictation. Usage totals and Insights count only the dictations kept. Audio kept from failed dictations follows the same age limit.")) {
                    Picker(L10n.tr("Keep history"), selection: Binding(
                        get: { model.settings.historyRetention },
                        set: { retention in
                            if model.historyRemoved(by: retention) > 0 { pendingRetention = retention } else { model.setHistoryRetention(retention) }
                        }
                    )) {
                        Text(L10n.tr("Forever")).tag(HistoryRetention.forever)
                        Text(L10n.tr("Latest 100")).tag(HistoryRetention.latest100)
                        Text(L10n.tr("3 days")).tag(HistoryRetention.threeDays)
                        Text(L10n.tr("2 weeks")).tag(HistoryRetention.twoWeeks)
                        Text(L10n.tr("3 months")).tag(HistoryRetention.threeMonths)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .settingChild()
            }
            SettingRow(L10n.tr("Clean now"), info: L10n.tr("Deletes every saved dictation and the audio of ones that couldn’t be transcribed, right away. Usage totals and Insights shrink with them.")) {
                Button(L10n.tr("Clean now…"), role: .destructive) { pendingCleanAll = true }
                    .disabled(model.history.isEmpty && model.failedDictations.isEmpty)
            }
            .settingAnchor("cleanNow")
        }

        SettingsSection(L10n.tr("Learning")) {
            SettingToggle(L10n.tr("Learn from my corrections"), info: L10n.tr("Words you fix in History, or in the text field within 30 seconds of a paste, are added to Vocabulary. With Medium cleanup, each English fix and a few words around it are first reviewed by the selected notes model."), isOn: setting(\.learnCorrections))
                .settingAnchor("learnCorrections")
            if model.settings.learnCorrections {
                SettingToggle(L10n.tr("Notify when a word is learned"), info: L10n.tr("Show what was added to Vocabulary, with Undo. When off, words are still learned quietly; review them in Vocabulary."), isOn: setting(\.notifyLearnedCorrections))
                    .settingChild()
            }
            SettingRow(L10n.tr("Writing examples"), caption: styleExamplesCaption, info: styleExamplesInfo) {
                Button(L10n.tr("Forget"), role: .destructive) { model.forgetStyleExamples() }
                    .disabled(model.styleExamples?.count ?? 0 == 0)
            }
            .settingAnchor("writingExamples")
        }
    }

    static let spokenLanguages = [
        (code: "en", name: L10n.tr("English")), (code: "hi", name: L10n.tr("Hindi")), (code: "es", name: L10n.tr("Spanish")),
        (code: "fr", name: L10n.tr("French")), (code: "de", name: L10n.tr("German")), (code: "it", name: L10n.tr("Italian")),
        (code: "pt", name: L10n.tr("Portuguese")), (code: "ja", name: L10n.tr("Japanese")), (code: "ko", name: L10n.tr("Korean")),
        (code: "zh", name: L10n.tr("Chinese")), (code: "ar", name: L10n.tr("Arabic")), (code: "tr", name: L10n.tr("Turkish")),
    ]

    private var languageChoices: [(code: String, name: String)] {
        let selected = model.selectedModel
        let choices = selected.languages.map { codes in
            codes.map { (code: $0, name: L10n.locale.localizedString(forLanguageCode: $0) ?? $0) }.sorted { $0.name < $1.name }
        } ?? Self.spokenLanguages
        let current = model.settings.language
        guard current != "auto", !choices.contains(where: { $0.code == current }) else { return choices }
        let name = L10n.locale.localizedString(forLanguageCode: current) ?? current
        return choices + [(code: current, name: L10n.tr("%@ (not supported by %@)", String(name), String(selected.name)))]
    }

    private var dictationLanguageNames: [String] {
        languageChoices.filter { model.settings.dictationLanguages.contains($0.code) }.map(\.name)
    }

    private var dictationLanguagesLabel: String {
        let names = dictationLanguageNames
        return names.isEmpty ? L10n.tr("All languages") : names.count > 2 ? L10n.tr("%@ languages", String(names.count)) : names.joined(separator: ", ")
    }

    private var showsChineseScript: Bool {
        let language = model.settings.language
        return language == "auto" ? model.selectedModel.languages?.contains("zh") ?? true : SpeechModel.engineLanguage(language) == "zh"
    }

    private func dictates(_ code: String) -> Binding<Bool> {
        Binding(
            get: { model.settings.dictationLanguages.contains(code) },
            set: { isOn in
                if isOn { model.settings.dictationLanguages.insert(code) } else { model.settings.dictationLanguages.remove(code) }
                model.saveSettings()
            }
        )
    }

    private var sendToClaude: Binding<Bool> {
        Binding(get: { model.settings.sendToClaude }, set: { isOn in
            model.settings.sendToClaude = isOn
            model.saveSettings()
            guard isOn else { return }
            // Let open Electron apps build their accessibility tree before the first dictation reads it.
            NSWorkspace.shared.runningApplications.forEach(ClaudePrompt.prepare)
            Task { await ClaudePrompt.requestTerminalPermission(); permissionCheck += 1 }
        })
    }

    private struct ScriptableTerminal {
        let bundleID: String
        let name: String
        let isOpen: Bool
        let allowed: Bool
    }

    /// Installed scriptable terminals and whether BetterWispr may ask them for their focused tab, checked off the main thread.
    private func loadTerminals() async {
        guard model.settings.sendToClaude else { return }
        var found: [ScriptableTerminal] = []
        for bundleID in ClaudePrompt.scriptableTerminals {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { continue }
            let allowed = await ClaudePrompt.terminalAllowed(bundleID)
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            found.append(ScriptableTerminal(bundleID: bundleID, name: name, isOpen: allowed != nil, allowed: allowed == true))
        }
        terminals = found
    }

    private var musicModeWhileDictating: Binding<Bool> {
        Binding(get: { model.settings.musicModeWhileDictating }, set: { isOn in
            model.settings.musicModeWhileDictating = isOn
            model.saveSettings()
            guard isOn else { return }
            if #available(macOS 14.2, *) {
                Task { await SystemAudioMute.requestPermission() }
            } else {
                Task { await AppleEventMediaPlayers.requestPermission() }
            }
        })
    }

    private var pauseMediaWhileDictating: Binding<Bool> {
        Binding(get: { model.settings.pauseMediaWhileDictating }, set: { isOn in
            model.settings.pauseMediaWhileDictating = isOn
            model.saveSettings()
            if isOn { Task { await AppleEventMediaPlayers.requestPermission() } }
        })
    }

    private var muteOtherAppsWhileDictating: Binding<Bool> {
        Binding(get: { model.settings.muteOtherAppsWhileDictating }, set: { isOn in
            model.settings.muteOtherAppsWhileDictating = isOn
            model.saveSettings()
            guard isOn, #available(macOS 14.2, *) else { return }
            Task { await SystemAudioMute.requestPermission() }
        })
    }

    private func includes(_ calendar: CalendarInfo) -> Binding<Bool> {
        Binding(
            get: { !model.settings.excludedCalendarIDs.contains(calendar.id) },
            set: { isOn in
                if isOn { model.settings.excludedCalendarIDs.remove(calendar.id) } else { model.settings.excludedCalendarIDs.insert(calendar.id) }
                model.saveSettings()
            }
        )
    }

    private var behaviorCaption: String {
        switch model.settings.dictationMode {
        case .hold: L10n.tr("Hold to speak and release to finish. Or tap once to dictate hands-free, then press again or click ✓ to finish.")
        case .holdOnly: L10n.tr("Dictation runs only while you hold the shortcut. Release to finish. A quick tap never starts hands-free dictation.")
        case .toggle: L10n.tr("Press once to speak. Press again or click ✓ to finish.")
        }
    }

    private func setting<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { model.settings[keyPath: keyPath] = $0; model.saveSettings() }
        )
    }

    private func sound(_ cue: DictationSound) -> Binding<String> {
        Binding(
            get: { model.settings.soundName(for: cue) },
            set: { model.settings.sounds[cue] = $0; model.saveSettings(); model.playFeedback(cue) }
        )
    }
}

private struct ShortcutRecorder: View {
    enum Kind { case dictation, cancel, selectedText, format }

    let model: AppModel
    let kind: Kind
    @State private var monitor: Any?
    @State private var held: ShortcutModifiers = []
    @State private var gesture: ShortcutModifiers = []
    @State private var modifierCandidate: DictationShortcut?
    @State private var feedback: String?
    @State private var recorderID = UUID()

    private var isCapturing: Bool { monitor != nil }
    /// Only the dictation and Dictate and format shortcuts take a two-modifier chord.
    private var takesChord: Bool { kind == .dictation || kind == .format }
    private var shortcut: DictationShortcut? {
        switch kind {
        case .dictation: model.settings.shortcut
        case .cancel: model.settings.cancelShortcut
        case .selectedText: model.settings.selectedTextShortcut
        case .format: model.settings.formatShortcut
        }
    }
    private var title: String {
        switch kind {
        case .dictation: L10n.tr("Keyboard shortcut")
        case .cancel: L10n.tr("Cancel shortcut")
        case .selectedText: L10n.tr("Clean up selected text")
        case .format: L10n.tr("Dictate and format")
        }
    }
    private var placeholder: String { kind == .dictation ? "" : L10n.tr("Set Shortcut…") }
    private var defaultShortcut: DictationShortcut? {
        switch kind {
        case .dictation: .optionSpace
        case .format: .fnControl
        case .cancel, .selectedText: nil
        }
    }

    var body: some View {
        Group {
            shortcutRow
            microphoneKeyOption
        }
        .animation(.ui, value: isCapturing)
        .onChange(of: feedback) { _, text in if let text { AccessibilityNotification.Announcement(text).post() } }
        .onChange(of: model.capturingRecorder) { _, recorder in
            if recorder != recorderID { stop() }
        }
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stop() }
    }

    private var shortcutRow: some View {
        SettingRow(title, caption: caption) {
            HStack(spacing: 6) {
                if kind == .dictation, shortcut != .f5, model.capturingRecorder == nil {
                    Button(L10n.tr("Use F5")) { model.changeShortcut(.f5) }
                        .buttonStyle(.bordered)
                }
                if let defaultShortcut, shortcut != defaultShortcut, !isCapturing {
                    Button(L10n.tr("Reset to %@", String(defaultShortcut.spokenName)), systemImage: "arrow.counterclockwise") {
                        stop()
                        change(defaultShortcut)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help(L10n.tr("Reset to %@", String(defaultShortcut.displayName)))
                    .transition(.opacity)
                } else if defaultShortcut == nil, shortcut != nil, !isCapturing {
                    Button(L10n.tr("Clear"), systemImage: "xmark.circle") { change(nil) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help(clearHelp)
                    .transition(.opacity)
                }
                recordButton
                    .accessibilityLabel(isCapturing ? L10n.tr("%@, waiting for keys", String(title)) : L10n.tr("%@, %@", String(title), String(shortcut?.spokenName ?? L10n.tr("not set"))))
                    .accessibilityHint(kind == .dictation ? L10n.tr("Click, then press a shortcut, or press and release a modifier key such as Option.")
                                                          : L10n.tr("Click, then press a shortcut that includes a key, such as Control Option K."))
            }
            .disabled(model.isBusy)
        }
    }

    @ViewBuilder private var microphoneKeyOption: some View {
        if kind == .dictation, shortcut == .f5 || model.microphoneKeyRecoveryNeeded {
            SettingToggle(L10n.tr("Use the internal keyboard’s microphone key"),
                          caption: L10n.tr("Press the microphone key without Fn. Turning this off or quitting BetterWispr restores its Apple action."),
                          isOn: Binding(get: { model.microphoneKeyOptionEnabled }, set: model.setMicrophoneKeyRemapped))
                .disabled(model.isBusy || model.capturingRecorder != nil || model.microphoneKeyRecoveryNeeded)
            if model.microphoneKeyRecoveryNeeded {
                Button(L10n.tr("Retry restoring the microphone key")) { model.retryMicrophoneKeyRecovery() }
                    .disabled(model.isBusy || model.capturingRecorder != nil)
            }
        }
        if kind == .dictation, let error = model.microphoneKeyError {
            Text(error).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var clearHelp: String {
        switch kind {
        case .cancel: L10n.tr("Remove the cancel shortcut")
        default: L10n.tr("Remove the clean up shortcut")
        }
    }

    private var caption: String? {
        if isCapturing {
            return feedback ?? (kind == .dictation ? L10n.tr("Press and release ⌃, ⌥, ⇧, ⌘ or Fn alone, press and release two modifiers together, use a key combination, or press an F-key. Esc cancels.")
                                : kind == .format ? L10n.tr("Hold ⌃, ⌥ or ⌘ and press a key, press and release two modifiers together, or press an F-key. Esc leaves it as it is.")
                                                  : L10n.tr("Hold ⌃, ⌥ or ⌘ and press a key, or press an F-key. Esc leaves it as is."))
        }
        switch kind {
        case .dictation:
            if shortcut == .f5 { return L10n.tr("If F5 starts Apple Dictation, press Fn–F5 or use standard function keys in macOS Keyboard settings.") }
            if shortcut?.keyCode == UInt32(kVK_Function) { return L10n.tr("Needs Accessibility. Set “Press 🌐 key to” to “Do Nothing” in Keyboard settings.") }
            if shortcut?.isPlainChord == true { return L10n.tr("Needs Accessibility. Either side of each key works.") }
            return shortcut?.isModifierOnly == true ? L10n.tr("Needs Accessibility. Uses the left or right key you recorded.") : L10n.tr("Starts dictation from any app.")
        case .cancel: return L10n.tr("Also cancels a dictation from any app. Esc always does.")
        case .selectedText: return L10n.tr("Edits the text you select in any app with your cleanup provider from Style. English only.")
        case .format:
            let shapes = L10n.tr("Dictates, then shapes the text for the app you’re in, such as an email or a chat message, with your cleanup provider from Style. English only.")
            guard shortcut?.isModifierOnly == true else { return shapes }
            return L10n.tr("%@ Hold both keys while you speak. Needs Accessibility.", String(shapes))
        }
    }

    @ViewBuilder private var recordButton: some View {
        let button = Button {
            if isCapturing { stop() } else { start() }
        } label: {
            Text(isCapturing ? (held.isEmpty ? L10n.tr("Type shortcut…") : held.symbols + " …") : (shortcut?.displayName ?? placeholder))
                .frame(minWidth: 96)
                .contentTransition(.opacity)
        }
        if isCapturing { button.buttonStyle(.borderedProminent) } else { button.buttonStyle(.bordered) }
    }

    private func start() {
        held = []
        gesture = []
        modifierCandidate = nil
        feedback = nil
        model.beginKeyCapture(recorderID)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            MainActor.assumeIsolated { capture(event) }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        modifierCandidate = nil
        model.endKeyCapture(recorderID)
    }

    private func change(_ shortcut: DictationShortcut?) {
        switch kind {
        case .dictation: if let shortcut { model.changeShortcut(shortcut) }
        case .cancel: model.changeCancelShortcut(shortcut)
        case .selectedText: model.changeSelectedTextShortcut(shortcut)
        case .format: if let shortcut { model.changeFormatShortcut(shortcut) }
        }
    }

    private func capture(_ event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers = ShortcutModifiers(Self.modifierFlags.filter { flags.contains($0.flag) }.map(\.modifier))
        // Arrow and F-key presses also carry the Fn flag, so only track Fn from its own key transitions.
        guard event.type == .keyDown else {
            if flags.contains(.function) { modifiers.insert(.function) }
            return modifiersChanged(to: modifiers, keyCode: Int(event.keyCode))
        }
        modifierCandidate = nil
        gesture = []
        if Int(event.keyCode) == kVK_Escape, modifiers.isEmpty { return stop() }
        let key = Self.keyNames[Int(event.keyCode)] ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        guard let shortcut = DictationShortcut(keyCode: UInt32(event.keyCode), modifiers: modifiers, key: key) else {
            let displayedKey = DictationShortcut.localizedKeyName(keyCode: UInt32(event.keyCode), fallback: key)
            let pressed = modifiers.isEmpty ? displayedKey : modifiers.symbols + " " + displayedKey
            feedback = key.isEmpty ? L10n.tr("That key can’t be a shortcut. Try another.")
                                   : L10n.tr("%@ is for typing, so it can’t be a shortcut. Hold ⌃, ⌥ or ⌘ with it.", String(pressed))
            return NSSound.beep()
        }
        change(shortcut)
        stop()
    }

    private func modifiersChanged(to modifiers: ShortcutModifiers, keyCode: Int) {
        if let candidate = modifierCandidate, candidate.keyCode == UInt32(keyCode), modifiers.isEmpty {
            change(candidate)
            return stop()
        }
        modifierCandidate = nil
        if modifiers.rawValue.nonzeroBitCount > held.rawValue.nonzeroBitCount { gesture = modifiers }
        if takesChord, modifiers.isEmpty, gesture.rawValue.nonzeroBitCount >= 2, gesture.isDisjoint(with: .function),
           let own = DictationShortcut.modifier(for: UInt32(keyCode)), gesture.contains(own),
           let key = Self.keyNames[keyCode],
           let chord = DictationShortcut(keyCode: UInt32(keyCode), modifiers: gesture.subtracting(own), key: key) {
            change(chord)
            return stop()
        }
        if held.isEmpty, !modifiers.isEmpty {
            feedback = nil
            if modifiers == DictationShortcut.modifier(for: UInt32(keyCode)), let key = Self.keyNames[keyCode] {
                modifierCandidate = DictationShortcut(keyCode: UInt32(keyCode), modifiers: [], key: key)
            }
        } else if !modifiers.isSuperset(of: held), !takesChord || held.rawValue.nonzeroBitCount < 2, feedback == nil {
            feedback = L10n.tr("Press and release one modifier alone, or hold the modifiers and press another key.")
        }
        held = modifiers
    }

    private static let modifierFlags: [(flag: NSEvent.ModifierFlags, modifier: ShortcutModifiers)] = [
        (.control, .control), (.option, .option), (.shift, .shift), (.command, .command)
    ]

    private static let keyNames: [Int: String] = [
        kVK_Control: "Left Control", kVK_RightControl: "Right Control", kVK_Option: "Left Option", kVK_RightOption: "Right Option",
        kVK_Shift: "Left Shift", kVK_RightShift: "Right Shift", kVK_Command: "Left Command", kVK_RightCommand: "Right Command",
        kVK_Function: "Fn", kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Delete: "Delete", kVK_ForwardDelete: "Forward Delete",
        kVK_Escape: "Esc", kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14",
        kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20"
    ]
}

/// Picks the input for dictation and meetings; switching applies to a running meeting immediately.
struct MicrophonePicker<Label: View>: View {
    let model: AppModel
    @ViewBuilder let label: Label

    var body: some View {
        Picker(selection: Binding(get: { model.settings.microphone?.id },
                                  set: { id in model.selectMicrophone(model.microphoneChoices.first { $0.id == id }) })) {
            Text(model.automaticMicrophone.map { L10n.tr("Automatic (%@)", String($0.name)) } ?? L10n.tr("Automatic")).tag(String?.none)
            ForEach(model.microphoneChoices) { device in
                Text(model.microphones.contains { $0.id == device.id } ? device.name : L10n.tr("%@ (not connected)", String(device.name)))
                    .tag(Optional(device.id))
            }
        } label: {
            label
        }
    }
}

extension EnvironmentValues {
    /// True inside the Settings window's grouped forms, where the form draws row insets and separators.
    @Entry var inSettingsForm = false
    /// The Settings row that search or another page asked to reveal.
    @Entry var settingsFocus: String? = nil
}

extension View {
    /// Names a Settings row so search can scroll to it, and tints it briefly when it is revealed.
    func settingAnchor(_ id: String) -> some View { modifier(SettingAnchor(id: id)) }

    /// Indents a row that refines the setting above it.
    func settingChild() -> some View { padding(.leading, 18) }
}

private struct SettingAnchor: ViewModifier {
    let id: String
    @Environment(\.settingsFocus) private var focus

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor.opacity(focus == id ? 0.16 : 0))
                    .padding(.horizontal, -8)
                    .padding(.vertical, -4)
                    .animation(.ui, value: focus == id)
            }
            .id(id)
    }
}

struct SettingsSection<Content: View, Footer: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer
    @Environment(\.inSettingsForm) private var inForm

    init(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.title = title
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        if inForm {
            Section {
                content
            } header: {
                Text(title)
            } footer: {
                styledFooter
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title)
                Card(padding: 0) {
                    VStack(spacing: 0) { content }
                }
                styledFooter.padding(.horizontal, 4)
            }
        }
    }

    private var styledFooter: some View {
        footer
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension SettingsSection where Footer == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title, content: content) { EmptyView() }
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    var caption: String?
    var info: String?
    @ViewBuilder let control: Control
    @Environment(\.inSettingsForm) private var inForm

    init(_ title: String, caption: String? = nil, info: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.caption = caption
        self.info = info
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(title)
                    if let info { InfoButton(title: title, text: info) }
                }
                if let caption {
                    Text(caption)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.horizontal, inForm ? 0 : 16)
        .padding(.vertical, inForm ? 0 : 11)
        .frame(minHeight: inForm ? nil : 44)
        .animation(.ui, value: caption)
    }
}

struct SettingToggle: View {
    let title: String
    let caption: String?
    let info: String?
    @Binding var isOn: Bool

    init(_ title: String, caption: String? = nil, info: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.caption = caption
        self.info = info
        _isOn = isOn
    }

    var body: some View {
        SettingRow(title, caption: caption, info: info) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .controlSize(.small)
        }
    }
}

/// A small ⓘ button that shows a setting's longer explanation in a popover instead of under the row.
struct InfoButton: View {
    let title: String
    let text: String
    @State private var showsText = false

    var body: some View {
        Button { showsText.toggle() } label: {
            Image(systemName: "info.circle")
                .imageScale(.small)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(text)
        .accessibilityLabel(L10n.tr("More about %@", String(title)))
        .accessibilityHint(text)
        .popover(isPresented: $showsText, arrowEdge: .bottom) {
            Text(text)
                .font(.callout)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading)
                .padding(14)
        }
    }
}

struct RowDivider: View {
    @Environment(\.inSettingsForm) private var inForm

    var body: some View {
        if !inForm { Divider().padding(.leading, 16) }
    }
}

struct PermissionStatusRow: View {
    let title: String
    let caption: String
    let granted: Bool
    let action: () -> Void
    var openSettings: (() -> Void)? = nil

    var body: some View {
        SettingRow(title, caption: caption) {
            HStack {
                if granted {
                    Label(L10n.tr("Allowed"), systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .symbolRenderingMode(.multicolor)
                        .transition(.opacity)
                } else {
                    Button(L10n.tr("Allow…"), action: action)
                        .transition(.opacity)
                }
                if let openSettings {
                    Button(L10n.tr("Open Accessibility Settings"), action: openSettings)
                }
            }
        }
    }
}

/// The spoken commands reference, opened from Settings › Dictation.
private struct VoiceCommandsSheet: View {
    let commands: [(String, String)]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    ForEach(Array(commands.enumerated()), id: \.offset) { _, command in
                        LabeledContent {
                            Text(command.1)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.06), in: .capsule)
                        } label: {
                            Text(command.0)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text(L10n.tr("Voice commands"))
                } footer: {
                    Text(L10n.tr("Say these while dictating in English or Auto language. Words like “the Oxford comma” stay as written."))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button(L10n.tr("Done")) { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 540, height: 420)
    }
}
