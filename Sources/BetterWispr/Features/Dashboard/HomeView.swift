import AppKit
import BetterWisprCore
import SwiftUI

struct HomeView: View {
    @Bindable var model: AppModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        PageColumn(spacing: 26) {
                DictationPanel(model: model)

                if !model.partialTranscript.isEmpty && !model.isBusy && !model.settings.saveHistory {
                    latestDictation.transition(.opacity.combined(with: .move(edge: .top)))
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: L10n.tr("Usage")) {
                        if !model.history.isEmpty { PageLink(title: L10n.tr("Insights")) { model.selectedPage = .insights } }
                    }
                    UsageStats(history: model.history)
                    if !model.settings.saveHistory && !model.history.isEmpty {
                        Text(L10n.tr("History is off, so new dictations are not counted."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: L10n.tr("Recent")) {
                        if !model.history.isEmpty { PageLink(title: L10n.tr("View all %@", String(model.history.count.formatted()))) { model.selectedPage = .history } }
                    }
                    recent
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(L10n.tr("Setup"))
                    SetupTiles(model: model)
                }
        }
        .animation(.ui, value: model.history.first?.id)
        .animation(.ui, value: model.isBusy)
    }

    private var latestDictation: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: L10n.tr("Latest dictation")) {
                Button(L10n.tr("Copy"), systemImage: "doc.on.doc", action: model.copyLatestTranscript)
                    .buttonStyle(.borderless)
            }
            Card {
                Text(model.partialTranscript)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(L10n.tr("History is off. Copy these words before starting another dictation."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
        }
    }

    @ViewBuilder private var recent: some View {
        if model.history.isEmpty {
            Card(padding: 24) {
                VStack(spacing: 8) {
                    Image(systemName: model.settings.saveHistory ? "waveform" : "clock.badge.xmark")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text(model.settings.saveHistory ? L10n.tr("Nothing here yet") : L10n.tr("History is off"))
                        .font(.headline)
                    if model.settings.saveHistory {
                        ShortcutSentence(
                            format: model.settings.primaryShortcutIsHeld
                                ? L10n.tr("Hold %@ in any app and your words will show up here.")
                                : L10n.tr("Press %@ in any app and your words will show up here."),
                            label: model.settings.primaryTriggerName,
                            spoken: model.settings.primaryTriggerSpokenName)
                        .foregroundStyle(.secondary)
                    } else {
                        Text(L10n.tr("Turn on Save dictation history to find and reuse what you said."))
                            .foregroundStyle(.secondary)
                        PageLink(title: L10n.tr("Open Settings")) { model.showSettings(.privacy, focus: "saveHistory", using: openSettings) }
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            }
        } else {
            GroupCard {
                VStack(spacing: 0) {
                    ForEach(Array(model.history.prefix(5).enumerated()), id: \.element.id) { index, transcript in
                        if index > 0 { Divider().padding(.leading, 54) }
                        RecentRow(transcript: transcript, onCopy: { model.copyTranscript(transcript) }) {
                            model.selectedPage = .history
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
    }
}

private struct DictationPanel: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var recording: Bool { model.phase == .recording }
    private var working: Bool { model.phase == .preparing || model.phase == .transcribing }
    private var modelMissing: Bool { !model.isModelInstalled(model.selectedModel) }

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            MicButton(symbol: micSymbol, tint: recording ? .red : .accentColor, working: working, title: micTitle, action: micAction)
            VStack(alignment: .leading, spacing: 6) {
                headline
                    .font(.system(size: 19, weight: .semibold))
                    .tracking(-0.2)
                    .contentTransition(.opacity)
                detail
                    .transition(.opacity)
                    .id(detailID)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .padding(20)
        .background(.cardFill, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(recording ? Color.red.opacity(0.35) : .cardStroke))
        .animation(.ui, value: model.phase)
        .animation(.ui, value: model.microphoneGranted)
    }

    private var micSymbol: String {
        if recording { return "stop.fill" }
        if !model.microphoneGranted { return "mic.slash.fill" }
        return modelMissing ? "arrow.down" : "mic.fill"
    }

    private var micTitle: String {
        if recording { return L10n.tr("Finish") }
        if !model.microphoneGranted { return L10n.tr("Allow Microphone") }
        return modelMissing ? L10n.tr("Get Model") : L10n.tr("Start dictating")
    }

    private func micAction() {
        if recording || (model.microphoneGranted && !modelMissing) {
            model.toggleRecording()
        } else if !model.microphoneGranted {
            model.requestMicrophone()
        } else {
            model.selectedPage = .models
        }
    }

    @ViewBuilder private var headline: some View {
        switch model.phase {
        case .recording: Text(L10n.tr("Listening…"))
        case .preparing: Text(L10n.tr("Getting ready…"))
        case .transcribing: Text(L10n.tr("Transcribing…"))
        case .idle, .failed, .unpasted, .translationFailed, .cancelled, .completed, .sending, .asking:
            if !model.microphoneGranted || modelMissing {
                Text(greeting)
            } else {
                ShortcutSentence(
                    format: model.settings.primaryShortcutIsHeld
                        ? L10n.tr("Hold %@ to dictate anywhere")
                        : L10n.tr("Press %@ to dictate anywhere"),
                    label: model.settings.primaryTriggerName, spoken: model.settings.primaryTriggerSpokenName, spacing: 6)
            }
        }
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: L10n.tr("Good morning")
        case 12..<17: L10n.tr("Good afternoon")
        default: L10n.tr("Good evening")
        }
    }

    private var detailID: String {
        if recording { return "recording" }
        if working { return "working" }
        if !model.microphoneGranted { return "microphone" }
        return modelMissing ? "model" : "idle"
    }

    @ViewBuilder private var detail: some View {
        if recording {
            HStack(spacing: 12) {
                Waveform(mode: .listening(model.voiceLevels), animated: !reduceMotion, color: .red, count: 24,
                         animationInterval: model.isExtendedRecording ? DictationLimits.extendedFrameInterval : nil)
                    .scaleEffect(y: 1.4)
                    .accessibilityHidden(true)
                Text(durationLabel(model.recordingDuration))
                    .font(.body.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        } else if working {
            HStack(spacing: 12) {
                Waveform(mode: .processing, animated: !reduceMotion, color: .secondary, count: 24)
                    .accessibilityHidden(true)
                Text(L10n.tr("Your words will appear where you were typing."))
                    .foregroundStyle(.secondary)
            }
        } else if !model.microphoneGranted {
            Text(L10n.tr("BetterWispr needs your microphone to hear you."))
                .foregroundStyle(.secondary)
        } else if modelMissing {
            Text(L10n.tr("Download %@ once, then dictate offline.", String(model.selectedModel.localizedName)))
                .foregroundStyle(.secondary)
        } else {
            let location = model.selectedModel.processingLocation
            (Text(model.selectedModel.localizedName).fontWeight(.semibold).foregroundColor(.primary)
                + Text(verbatim: " · ")
                + Text(location.isOnDevice ? L10n.tr("Runs on this Mac") : location.disclosure))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)        }
    }

    @ViewBuilder private var actions: some View {
        Group {
            if model.isBusy {
                Button(L10n.tr("Cancel"), action: model.cancelRecording)
                    .controlSize(.large)
            } else {
                Button { model.selectedPage = .transcribe } label: {
                    Label(L10n.tr("Transcribe a File"), systemImage: "square.and.arrow.up")
                }
                .controlSize(.large)
            }
        }
        .fixedSize()
        .transition(.opacity)
    }
}

/// The large round button that starts and finishes dictation.
private struct MicButton: View {
    let symbol: String
    let tint: Color
    let working: Bool
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(working ? AnyShapeStyle(Color.secondary.opacity(0.25)) : AnyShapeStyle(tint.gradient))
                    .shadow(color: working ? .clear : tint.opacity(hovering ? 0.45 : 0.3), radius: hovering ? 12 : 8, y: 3)
                if working {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 58, height: 58)
            .brightness(hovering && !working ? 0.05 : 0)
            .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(working)
        .onHover { hovering = $0 }
        .animation(.ui, value: hovering)
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct UsageStats: View {
    let history: [Transcript]

    var body: some View {
        let insights = UsageInsights(history)
        let tiles = [
            StatTile(label: L10n.tr("Words dictated"), value: insights.current.words.formatted(), unit: nil),
            StatTile(label: L10n.tr("Speaking time"), value: speakingTime, unit: nil),
            StatTile(label: L10n.tr("Average pace"), value: insights.current.wordsPerMinute.formatted(), unit: L10n.tr("wpm")),
            StatTile(label: L10n.tr("Current streak"), value: insights.currentStreak.formatted(), unit: L10n.tr("Streak day unit", insights.currentStreak)),
        ]
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { ForEach(tiles, id: \.label) { $0.frame(minWidth: 128, idealWidth: 128) } }
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow { tiles[0]; tiles[1] }
                GridRow { tiles[2]; tiles[3] }
            }
        }
    }

    private var speakingTime: String {
        let seconds = history.reduce(0) { $0 + $1.duration }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
    }
}

private struct StatTile: View {
    let label: String
    let value: String
    let unit: String?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.system(size: 26, weight: .semibold))
                        .tracking(-0.4)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    if let unit {
                        Text(unit).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Text(label)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct RecentRow: View {
    let transcript: Transcript
    let onCopy: () -> Void
    let onOpen: () -> Void
    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            AppIconView(bundleID: transcript.appBundleID, size: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(transcript.text)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 5) {
                    if let name = AppIconCache.name(for: transcript.appBundleID) { Text(name); Text(verbatim: "·") }
                    Text(durationLabel(transcript.duration)).monospacedDigit()
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            ZStack(alignment: .trailing) {
                Text(transcript.createdAt, format: .relative(presentation: .named))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .opacity(hovering || copied ? 0 : 1)
                Button {
                    onCopy()
                    copied = true
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 26, height: 26)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(copied ? Color.green : .secondary)
                .opacity(hovering || copied ? 1 : 0)
                .help(L10n.tr("Copy dictation"))
                .accessibilityLabel(L10n.tr("Copy dictation"))
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(hovering ? Color.primary.opacity(0.035) : .clear)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .animation(.ui, value: hovering)
        .animation(.ui, value: copied)
        .contextMenu {
            Button(L10n.tr("Copy"), action: onCopy)
            Button(L10n.tr("Show in History"), action: onOpen)
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

private struct SetupTiles: View {
    let model: AppModel
    @Environment(\.openSettings) private var openSettings
    @State private var subscriptionSignedIn = false

    var body: some View {
        let speech = model.selectedModel
        let installed = model.isModelInstalled(speech)
        let signInMissing = speech.engine == .codex && !subscriptionSignedIn
        let onOlderParakeet = ["parakeet-v3", "parakeet-v2"].contains(speech.id)
        let speechDetail = if speech.processingLocation.isOnDevice {
            installed ? (onOlderParakeet ? L10n.tr("Try Parakeet Ultra") : L10n.tr("Runs on this Mac")) : L10n.tr("Not downloaded yet")
        } else {
            signInMissing ? L10n.tr("Sign in with codex login in Terminal") : speech.connection.map { L10n.tr("Sends audio to %@", String($0.endpoint)) } ?? speech.processingLocation.disclosure
        }
        let tiles = [
            SetupTile(
                symbol: speech.processingLocation.isOnDevice ? "cpu" : "network", color: .purple, title: L10n.tr("Speech model"), value: speech.localizedName,
                detail: speechDetail,
                ready: installed && !signInMissing
            ) { model.selectedPage = .models },
            SetupTile(
                symbol: "mic.fill", color: .green, title: L10n.tr("Microphone"), value: microphoneName,
                detail: model.microphoneGranted ? (model.settings.microphone == nil ? L10n.tr("Follows Sound settings") : L10n.tr("Chosen in Settings")) : L10n.tr("Access needed"),
                ready: model.microphoneGranted
            ) { model.microphoneGranted ? model.showSettings(.dictation, focus: "microphone", using: openSettings) : model.requestMicrophone() },
            SetupTile(
                symbol: "doc.on.clipboard.fill", color: .blue, title: L10n.tr("Delivery"),
                value: model.settings.autoPaste && model.accessibilityGranted ? L10n.tr("Pastes into apps") : L10n.tr("Copies to clipboard"),
                detail: model.accessibilityGranted ? L10n.tr("Accessibility allowed") : L10n.tr("Allow Accessibility to paste"),
                ready: model.accessibilityGranted
            ) { model.accessibilityGranted ? model.showSettings(.output, focus: "autoPaste", using: openSettings) : model.requestAccessibility() },
        ]
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { ForEach(tiles, id: \.title) { $0.frame(minWidth: 168, idealWidth: 168, maxHeight: .infinity) } }
            VStack(spacing: 12) { ForEach(tiles, id: \.title) { $0 } }
        }
        .task(id: speech.id) { subscriptionSignedIn = CodexSpeechProvider.isSignedIn }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            subscriptionSignedIn = CodexSpeechProvider.isSignedIn
        }
    }

    private var microphoneName: String {
        if let chosen = model.settings.microphone { return chosen.name }
        return model.automaticMicrophone?.name ?? L10n.tr("Automatic")
    }
}

private struct SetupTile: View {
    let symbol: String
    let color: Color
    let title: String
    let value: String
    let detail: String
    let ready: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                SymbolTile(symbol: symbol, color: ready ? color : .orange, size: 30)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Text(title).font(.body.weight(.semibold))
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .opacity(hovering ? 1 : 0)
                            .offset(x: hovering ? 0 : -4)
                    }
                    Text(value)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(ready ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.orange))
                        .lineLimit(2, reservesSpace: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.cardFill, in: .rect(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(hovering ? Color.accentColor.opacity(0.45) : Color.cardStroke)
            }
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(PressableButtonStyle())
        .onHover { hovering = $0 }
        .animation(.ui, value: hovering)
        .accessibilityElement(children: .combine)
        .accessibilityHint(ready ? L10n.tr("Opens settings") : L10n.tr("Fixes this setup step"))
    }
}
