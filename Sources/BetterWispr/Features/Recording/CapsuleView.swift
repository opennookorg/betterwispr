import BetterWisprCore
import SwiftUI

struct CapsuleView: View {
    @Bindable var model: AppModel
    let hover: CapsuleHover
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var highlightedTranslationLanguage: String?
    @FocusState private var translationListFocused: Bool

    private var isRecording: Bool { model.phase == .recording }
    private var isMeetingCapturing: Bool { model.meetings.capturingID != nil }
    private var isNotetaking: Bool { !model.isBusy && isMeetingCapturing }
    private var isMeetingRecording: Bool { model.meetings.capturing?.phase == .recording }
    private var failure: DictationFailure? {
        model.failure ?? (model.phase != .idle ? nil : model.meetings.message.map {
            DictationFailure(title: L10n.tr("Notetaker needs attention"), message: $0)
        })
    }
    private var meetingPrompt: DetectedMeeting? { model.meetingPrompt }
    private var atTop: Bool { model.showsCapsuleAtTop }
    private var position: CapsulePlacement { atTop ? .bottomCenter : model.settings.capsulePlacement }
    /// Whether the capsule hangs from the top, where its extras open downward.
    private var hangs: Bool { atTop || position.restsAtTop }
    private var showsCard: Bool {
        switch model.phase {
        case .cancelled, .completed, .unpasted, .failed, .sending, .asking, .translationFailed: true
        default: failure != nil || meetingPrompt != nil
        }
    }
    private var surfaceRadius: CGFloat {
        if model.phase != .idle { 24 } else if failure == nil, meetingPrompt != nil { 26 } else if showsCard { 22 } else { 18 }
    }
    private var showsToolbar: Bool { !showsCard && !model.isBusy && !isMeetingCapturing && hover.isHovering }
    private var spring: Animation? { reduceMotion ? nil : .spring(duration: 0.26, bounce: 0) }
    private var swap: AnyTransition { reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92, anchor: hangs ? .top : position.transitionAnchor)) }
    private var padding: EdgeInsets { atTop ? EdgeInsets(top: 8, leading: 12, bottom: 0, trailing: 12) : position.contentInsets }
    private var isSide: Bool { position.restsOnSide }
    /// A side capsule is a column that reads top to bottom, so its cards are narrow and its content stacks.
    private var cardWidth: CGFloat { isSide ? 196 : 360 }

    var body: some View {
        Group {
            if isSide {
                HStack(alignment: .center, spacing: 8) {
                    if position == .rightEdge { sideExtras }
                    VStack(spacing: 6) {
                        if isRecording && model.showsTranslationLanguages {
                            translationLanguageList
                        }
                        surface
                    }
                    if position == .leftEdge { sideExtras }
                }
                .padding(padding)
                .frame(width: position.panelSize.width, height: position.panelSize.height, alignment: position.alignment)
            } else {
                stack
                    .padding(padding)
                    .frame(width: CapsulePlacement.capsuleWidth, height: CapsulePlacement.capsuleHeight, alignment: atTop ? .top : position.alignment)
            }
        }
        .coordinateSpace(name: "capsule")
        .onPreferenceChange(CapsuleRegions.self) { hover.update(regions: $0) }
        .environment(\.colorScheme, .dark)
        .animation(spring, value: model.phase)
        .animation(spring, value: model.isHeldSession)
        .animation(spring, value: model.meetings.capturing?.phase)
        .animation(spring, value: model.liveTranscript.isEmpty)
        .animation(spring, value: failure)
        .animation(spring, value: meetingPrompt)
        .animation(spring, value: hover.isHovering)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hover.target)
        .onChange(of: failure) {
            guard let failure else { return }
            AccessibilityNotification.Announcement("\(failure.title) \(failure.message)").post()
        }
        .onChange(of: meetingPrompt) {
            guard let meetingPrompt else { return }
            let platform = String(meetingPrompt.platform.name)
            let announcement = model.meetingDetector.deadline.map {
                L10n.tr("%@ meeting detected. You can start the notetaker from the capsule. It closes in %@ seconds.", platform, String(Int($0.timeIntervalSinceNow.rounded())))
            } ?? L10n.tr("%@ meeting detected. You can start the notetaker from the capsule.", platform)
            AccessibilityNotification.Announcement(announcement).post()
        }
        .onChange(of: model.unpasted) {
            guard model.unpasted != nil else { return }
            AccessibilityNotification.Announcement(L10n.tr("Copied, not pasted. Press Command V to paste it.")).post()
        }
        .onChange(of: model.phase) {
            switch model.phase {
            case .cancelled:
                AccessibilityNotification.Announcement(model.canUndoCancellation ? L10n.tr("Transcript cancelled. Undo is available for five seconds.") : L10n.tr("Transcript cancelled.")).post()
            case .completed(let message): AccessibilityNotification.Announcement(message).post()
            case .sending: AccessibilityNotification.Announcement(L10n.tr("Sending. Dictate again to add more first.")).post()
            case .asking(let question): AccessibilityNotification.Announcement("\(question.title) \(question.message)").post()
            case .translationFailed:
                AccessibilityNotification.Announcement(L10n.tr("Couldn’t translate dictation")).post()
            default: break
            }
        }
    }

    /// A side capsule's tooltip and live preview, grown inward from the edge beside the pill.
    @ViewBuilder private var sideExtras: some View {
        VStack(alignment: position == .leftEdge ? .leading : .trailing, spacing: 6) {
            if !model.isBusy, !showsCard, let target = hover.target {
                tooltip(for: target)
            }
            if !model.showsTranslationLanguages, model.isBusy, !model.liveTranscript.isEmpty {
                livePreview
            }
        }
        .frame(maxWidth: 96, alignment: position == .leftEdge ? .leading : .trailing)
    }

    /// The pill, its tooltip and live preview along the top or bottom of the screen.
    private var stack: some View {
        VStack(spacing: 6) {
            if hangs {
                surface
                extras
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
                extras
                surface
            }
        }
    }

    @ViewBuilder private var extras: some View {
        if isRecording && model.showsTranslationLanguages {
            translationLanguageList
        } else if !showsCard, let target = hover.target {
            tooltip(for: target)
        }
        if !model.showsTranslationLanguages, model.isBusy, !model.liveTranscript.isEmpty {
            livePreview
        }
    }

    private var surface: some View {
        VStack(spacing: 0) {
            if let failure {
                failureCard(failure)
                    .transition(swap)
            } else if model.phase == .translationFailed, let recovery = model.translationRecovery {
                failureCard(DictationFailure(title: L10n.tr("Couldn’t translate dictation"), message: recovery.message),
                            translationSource: recovery.source)
                    .transition(swap)
            } else if let text = model.unpasted {
                unpastedCard(text)
                    .transition(swap)
            } else if model.phase == .cancelled {
                cancellationCard
                    .transition(swap)
            } else if model.phase == .sending {
                sendingCard
                    .transition(swap)
            } else if case .asking(let question) = model.phase {
                questionCard(question)
                    .transition(swap)
            } else if case .completed(let message) = model.phase {
                completionCard(message)
                    .transition(swap)
            } else if let meetingPrompt {
                meetingCard(meetingPrompt)
                    .transition(swap)
            } else if isNotetaking {
                notetakingPill
                    .transition(swap)
            } else if model.isBusy {
                dictationPill
                    .transition(swap)
            } else if showsToolbar {
                controls
                    .transition(swap)
            } else if isSide {
                Color.clear.frame(width: 6, height: 36)
            } else {
                Color.clear.frame(width: 36, height: 6)
            }
        }
        .background {
            if !showsToolbar {
                CapsuleGlass(cornerRadius: surfaceRadius)
            }
        }
        .overlay(alignment: .bottom) {
            if showsCard, let deadline = model.cardDeadline {
                CapsuleCountdown(deadline: deadline, duration: model.cardDuration)
                    .padding(.horizontal, 22)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if isNotetaking && isMeetingRecording && !showsCard {
                Capsule().strokeBorder(Color(red: 0, green: 0.73, blue: 0.51), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .capsuleRegion(.surface)
        .accessibilityElement(children: .contain)
    }

    private func tooltip(for target: CapsuleHover.Target) -> some View {
        Group {
            if isSide {
                VStack(alignment: position == .rightEdge ? .trailing : .leading, spacing: 2) {
                    Text(tooltipTitle(for: target))
                    if target == .microphone {
                        Text(model.settings.primaryTriggerName).fontWeight(.semibold)
                    }
                    if target == .dictation {
                        Text(L10n.tr("Esc to cancel")).foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack(spacing: 4) {
                    Text(tooltipTitle(for: target))
                    if target == .microphone {
                        Text(model.settings.primaryTriggerName).fontWeight(.semibold)
                    }
                    if target == .dictation {
                        Text(L10n.tr("Esc to cancel")).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background { CapsuleGlass(cornerRadius: 14) }
        .allowsHitTesting(false)
        .transition(swap)
        .accessibilityElement(children: .combine)
    }

    private func tooltipTitle(for target: CapsuleHover.Target) -> String {
        switch target {
        case .microphone: L10n.tr("Dictate")
        case .notetaker:
            isMeetingCapturing ? L10n.tr("Stop notetaker") : L10n.tr("Start notetaker")
        case .meetingNotes: L10n.tr("Open meeting notes")
        case .dictation:
            switch model.phase {
            case .recording: model.isHeldSession ? L10n.tr("Release %@ to finish", String(model.activeTriggerName)) : L10n.tr("Finish dictation")
            case .transcribing: model.statusMessage.isEmpty ? L10n.tr("Transcribing…") : model.statusMessage
            default: L10n.tr("Starting microphone…")
            }
        case .surface, .translationLanguages: ""
        }
    }

    private func failureCard(_ failure: DictationFailure, translationSource: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: model.failure == nil ? "exclamationmark.triangle" : failure.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.yellow)
                    .accessibilityHidden(true)
                Text(failure.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button {
                    if translationSource == nil { dismissFailure() }
                    else { model.dismissCard() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 26, height: 26)
                        .background(.white.opacity(0.06), in: Circle())
                        .overlay { Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1) }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Dismiss error"))
                .accessibilityLabel(L10n.tr("Dismiss error"))
            }
            Text(failure.message)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(model.failure == nil && translationSource == nil ? nil : 4)
            if let translationSource {
                HStack(spacing: 8) {
                    Button(L10n.tr("Copy original")) { model.copyText(translationSource) }
                    Button(L10n.tr("Retry translation"), action: model.retryTranslation)
                }
                .buttonStyle(CapsuleCardButtonStyle())
                .foregroundStyle(.white)
            } else if failure.needsAccessibility {
                Button(L10n.tr("Allow Accessibility")) {
                    model.requestAccessibility()
                    model.dismissCard()
                }
                .buttonStyle(.bordered)
            } else if model.failure != nil {
                let retry = model.canRetryFailure
                    ? model.selectedModel.recordingAction(onDevice: (title: L10n.tr("Try again"), help: L10n.tr("Transcribe this recording again")))
                    : (title: L10n.tr("Try again"), help: L10n.tr("Start a new dictation"))
                Button(retry.title, action: model.retryFailure)
                    .help(retry.help)
                    .buttonStyle(.bordered)
            }
            if isMeetingCapturing {
                Button(L10n.tr("Stop notetaker"), action: model.meetings.stop)
                    .buttonStyle(.bordered)
            }
        }
        .padding(18)
        .frame(width: cardWidth, alignment: .leading)
    }

    private func unpastedCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .accessibilityHidden(true)
                Text(L10n.tr("Copied, not pasted."))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 4)
                Button {
                    model.copyText(text)
                    model.dismissCard()
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 26, height: 26)
                        .background(.white.opacity(0.06), in: Circle())
                        .overlay { Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1) }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Copy text"))
                .accessibilityLabel(L10n.tr("Copy text"))
            }
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(isSide ? nil : 4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: cardWidth, alignment: .leading)
    }

    private var cancellationCard: some View {
        Group {
            if isSide {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.tr("Transcript cancelled"))
                        .font(.system(size: 14, weight: .medium))
                    cancellationAction
                }
                .padding(18)
                .frame(width: cardWidth, alignment: .leading)
            } else {
                HStack(spacing: 16) {
                    Text(L10n.tr("Transcript cancelled"))
                        .font(.system(size: 14, weight: .medium))
                    Spacer(minLength: 0)
                    cancellationAction
                }
                .padding(.horizontal, 18)
                .frame(width: 400, height: 64)
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(CapsuleCardButtonStyle())
    }

    @ViewBuilder private var cancellationAction: some View {
        if model.canUndoCancellation {
            Button(L10n.tr("Undo", table: "Recording"), action: model.undoCancellation)
                .help(L10n.tr("Transcribe the audio you just cancelled"))
        } else {
            Button(L10n.tr("Dismiss"), action: model.dismissCard)
        }
    }

    private var sendingCard: some View {
        Group {
            if isSide {
                VStack(alignment: .leading, spacing: 10) {
                    sendingMessage
                    Button(L10n.tr("Don’t send"), action: model.holdBackReturn)
                        .help(L10n.tr("Leave the text pasted without sending it"))
                }
                .padding(18)
                .frame(width: cardWidth, alignment: .leading)
            } else {
                HStack(spacing: 10) {
                    sendingMessage
                    Spacer(minLength: 0)
                    Button(L10n.tr("Don’t send"), action: model.holdBackReturn)
                        .help(L10n.tr("Leave the text pasted without sending it"))
                }
                .padding(.horizontal, 18)
                .frame(width: 320, height: 56)
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(CapsuleCardButtonStyle())
    }

    private var sendingMessage: some View {
        HStack(spacing: 10) {
            Image(systemName: "return")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(red: 0.55, green: 0.9, blue: 0.7))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr("Sending…"))
                    .font(.system(size: 14, weight: .medium))
                Text(L10n.tr("%@ to add more", String(model.activeTriggerName)))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    private func questionCard(_ question: DictationQuestion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(question.title)
                .font(.system(size: 14, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(question.message)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
            Group {
                if isSide {
                    VStack(alignment: .leading, spacing: 8) {
                        Button(question.approval) { model.answerQuestion(true) }
                        Button(question.refusal) { model.answerQuestion(false) }
                    }
                } else {
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        Button(question.refusal) { model.answerQuestion(false) }
                        Button(question.approval) { model.answerQuestion(true) }
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(CapsuleCardButtonStyle())
        .padding(18)
        .frame(width: cardWidth, alignment: .leading)
    }

    private func completionCard(_ message: String) -> some View {
        Group {
            if isSide {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Color(red: 0.55, green: 0.9, blue: 0.7))
                        .accessibilityHidden(true)
                    Text(message)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(width: cardWidth)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color(red: 0.55, green: 0.9, blue: 0.7))
                        .accessibilityHidden(true)
                    Text(message)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 22)
                .frame(height: 48)
            }
        }
    }

    private func meetingCard(_ meeting: DetectedMeeting) -> some View {
        Group {
            if isSide {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 9) {
                        meetingLabel(meeting)
                        Spacer(minLength: 0)
                        meetingDismiss
                    }
                    if let deadline = model.meetingDetector.deadline {
                        MeetingPromptCountdown(deadline: deadline)
                    }
                    meetingActions(meeting)
                }
                .padding(14)
                .frame(width: cardWidth, alignment: .leading)
            } else {
                HStack(spacing: 11) {
                    meetingIcon
                    meetingLabel(meeting)
                    Spacer(minLength: 6)
                    if let deadline = model.meetingDetector.deadline {
                        MeetingPromptCountdown(deadline: deadline)
                    }
                    meetingActions(meeting)
                    meetingDismiss
                }
                .padding(.leading, 10)
                .padding(.trailing, 12)
                .frame(width: model.meetingDetector.deadline == nil ? 384 : 412, height: 52)
            }
        }
    }

    private var meetingIcon: some View {
        Image(systemName: "video.fill")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(red: 1, green: 0.78, blue: 0.28))
            .frame(width: 32, height: 32)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }

    private func meetingLabel(_ meeting: DetectedMeeting) -> some View {
        HStack(spacing: 9) {
            meetingIcon
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("Meeting detected"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color(red: 0.2, green: 0.84, blue: 0.47))
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text(meeting.platform.name)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func meetingActions(_ meeting: DetectedMeeting) -> some View {
        HStack(spacing: 0) {
            Button {
                model.meetingDetector.dismiss()
                model.startNotetaker(detectedCall: meeting)
            } label: {
                Text(L10n.tr("Start notetaker"))
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.leading, 12)
                    .padding(.trailing, 9)
                    .frame(height: 30)
                    .contentShape(Rectangle())
            }
            Rectangle()
                .fill(.white.opacity(0.18))
                .frame(width: 1, height: 14)
            Menu {
                Button(L10n.tr("Not now"), action: model.meetingDetector.dismiss)
                Button(L10n.tr("Turn off meeting detection")) {
                    model.settings.detectMeetings = false
                    model.saveSettings()
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 26, height: 30)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L10n.tr("More options"))
            .accessibilityLabel(L10n.tr("More options"))
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .background(.white.opacity(0.1), in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1) }
    }

    private var meetingDismiss: some View {
        Button(action: model.meetingDetector.dismiss) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 24, height: 24)
                .background(.white.opacity(0.06), in: Circle())
                .overlay { Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(L10n.tr("Dismiss"))
        .accessibilityLabel(L10n.tr("Dismiss meeting prompt"))
    }

    private func dismissFailure() {
        if model.failure != nil { model.dismissCard() }
        else { model.meetings.message = nil }
    }

    @ViewBuilder private var controls: some View {
        if isSide {
            sideControls
        } else {
            bottomControls
        }
    }

    /// A side capsule stacks its controls down the edge, with the tooltip beside it.
    private var sideControls: some View {
        VStack(spacing: 6) {
            Button(action: model.toggleRecording) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(hover.target == .microphone ? 0.12 : 0), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.tr("Start dictation"))
            .background { CapsuleGlass(cornerRadius: 22) }
            .capsuleRegion(.microphone)
            VStack(spacing: 0) {
                Button { model.startNotetaker() } label: {
                    Image(systemName: "record.circle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 26)
                        .background(.white.opacity(hover.target == .notetaker ? 0.12 : 0), in: Capsule())
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L10n.tr("Start notetaker"))
                .capsuleRegion(.notetaker)
                Button {
                    if let id = model.meetings.activeMeetingID {
                        model.onShowNotetaker?(id)
                    } else {
                        model.selectedPage = .meetings
                        model.onShowDashboard?()
                    }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.white.opacity(hover.target == .meetingNotes ? 1 : 0.6))
                        .frame(width: 36, height: 14)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L10n.tr("Open meeting notes"))
                .capsuleRegion(.meetingNotes)
            }
            .buttonStyle(.plain)
            .background { CapsuleGlass(cornerRadius: 18) }
        }
        .contextMenu {
            Picker(L10n.tr("Capsule position"), selection: Binding(get: { model.settings.capsulePlacement }, set: { model.settings.capsulePlacement = $0; model.saveSettings() })) {
                ForEach(CapsulePlacement.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Button(L10n.tr("Hide capsule"), action: model.hideIdleCapsule)
        }
    }

    private var bottomControls: some View {
        HStack(spacing: 4) {
            Button(action: model.toggleRecording) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 28)
                    .background(.white.opacity(hover.target == .microphone ? 0.1 : 0), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.tr("Start dictation"))
            .background { CapsuleGlass(cornerRadius: 14) }
            .capsuleRegion(.microphone)
            meetingButton
        }
        .contextMenu {
            Picker(L10n.tr("Capsule position"), selection: Binding(get: { model.settings.capsulePlacement }, set: { model.settings.capsulePlacement = $0; model.saveSettings() })) {
                ForEach(CapsulePlacement.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Button(L10n.tr("Hide capsule"), action: model.hideIdleCapsule)
        }
    }

    /// Confirmed words stay bright and the provisional tail is dimmed; only the newest two lines show.
    private var livePreview: some View {
        let live = model.liveTranscript
        let separator = live.confirmed.isEmpty || live.hypothesis.isEmpty ? "" : " "
        return (Text(live.confirmed).foregroundStyle(.white.opacity(0.92))
            + Text(separator)
            + Text(live.hypothesis).foregroundStyle(.white.opacity(0.5)))
            .font(.system(size: 13))
            .lineLimit(2)
            .truncationMode(.head)
            .multilineTextAlignment(position == .rightEdge ? .trailing : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 360, alignment: position == .rightEdge ? .trailing : .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background { CapsuleGlass(cornerRadius: 14) }
            .allowsHitTesting(false)
            .transition(swap)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.tr("Live preview"))
            .accessibilityValue(live.confirmed + separator + live.hypothesis)
    }

    @ViewBuilder private var dictationPill: some View {
        if isSide { sideDictationPill } else { bottomDictationPill }
    }

    /// A side capsule's dictation pill: its label and controls stacked down the capsule around a level meter.
    private var sideDictationPill: some View {
        VStack(spacing: 12) {
            VStack(spacing: 3) {
                Text(dictationTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.isHeldSession, model.phase == .recording {
                    Text(L10n.tr("Esc to cancel"))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            if isRecording { translationControls }
            if model.phase == .transcribing {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 22, height: 72)
                    .accessibilityLabel(L10n.tr("Transcribing"))
            } else {
                CapsuleWaveform(model: model, isNotetaking: isNotetaking, animated: !reduceMotion, count: 15, vertical: true)
                    .frame(width: 24, height: 88)
                    .background {
                        Capsule()
                            .fill(.white.opacity(0.1))
                            .frame(width: 4)
                            .allowsHitTesting(false)
                    }
                    .accessibilityLabel(waveformLabel)
            }
            if let keystroke = model.sendKeystroke {
                Image(systemName: keystroke == .return ? "return" : "keyboard")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 24, height: 16)
                    .help(L10n.tr("Presses %@ after pasting. Hold Shift to paste only.", String(keystroke.displayName)))
                    .accessibilityLabel(L10n.tr("Presses %@ after pasting", String(keystroke.spokenName)))
                    .transition(.opacity)
            }
            if !model.isHeldSession {
                HStack(spacing: 10) {
                    Button(action: model.cancelRecording) {
                        Image(systemName: "xmark")
                            .frame(width: 20, height: 20)
                            .background(.white.opacity(0.2), in: Circle())
                            .frame(width: 30, height: 30)
                            .contentShape(Circle())
                    }
                    .help(L10n.tr("Cancel dictation"))
                    .accessibilityLabel(L10n.tr("Cancel dictation"))
                    Button(action: model.toggleRecording) {
                        Image(systemName: "checkmark")
                            .foregroundStyle(.black.opacity(isRecording ? 1 : 0.45))
                            .frame(width: 20, height: 20)
                            .background(.white.opacity(isRecording ? 1 : 0.25), in: Circle())
                            .frame(width: 30, height: 30)
                            .contentShape(Circle())
                    }
                    .disabled(!isRecording)
                    .help(L10n.tr("Finish dictation"))
                    .accessibilityLabel(L10n.tr("Finish dictation"))
                }
            }
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .frame(width: 168)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: model.sendKeystroke)
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .contextMenu { Button(L10n.tr("Cancel dictation"), action: model.cancelRecording) }
        .accessibilityActions { Button(L10n.tr("Cancel dictation"), action: model.cancelRecording) }
        .capsuleRegion(.dictation)
    }

    private var dictationTitle: String {
        if model.phase == .transcribing { return L10n.tr("Transcribing…") }
        guard model.phase == .recording else { return L10n.tr("Starting microphone…") }
        return model.isHeldSession
            ? L10n.tr("Release %@ to finish", String(model.activeTriggerName))
            : L10n.tr("Finish dictation")
    }

    private var bottomDictationPill: some View {
        HStack(spacing: 4) {
            if !model.isHeldSession {
                Button(action: model.cancelRecording) {
                    Image(systemName: "xmark")
                        .frame(width: 18, height: 18)
                        .background(.white.opacity(0.2), in: Circle())
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .help(L10n.tr("Cancel dictation"))
                .accessibilityLabel(L10n.tr("Cancel dictation"))
            }
            if model.phase == .transcribing {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(model.statusMessage.isEmpty ? L10n.tr("Transcribing") : model.statusMessage)
            } else {
                CapsuleWaveform(model: model, isNotetaking: isNotetaking, animated: !reduceMotion, count: model.isHeldSession ? 13 : 9)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(waveformLabel)
            }
            if isRecording { translationControls }
            if showsSendKeystroke, let keystroke = model.sendKeystroke {
                Image(systemName: keystroke == .return ? "return" : "keyboard")
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 14, height: 24)
                    .help(L10n.tr("Presses %@ after pasting. Hold Shift to paste only.", String(keystroke.displayName)))
                    .accessibilityLabel(L10n.tr("Presses %@ after pasting", String(keystroke.spokenName)))
                    .transition(.opacity)
            }
            if !model.isHeldSession {
                Button(action: model.toggleRecording) {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.black.opacity(isRecording ? 1 : 0.45))
                        .frame(width: 18, height: 18)
                        .background(.white.opacity(isRecording ? 1 : 0.25), in: Circle())
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .disabled(!isRecording)
                .help(L10n.tr("Finish dictation"))
                .accessibilityLabel(L10n.tr("Finish dictation"))
            }
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .frame(width: dictationPillWidth, height: 28)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: model.sendKeystroke)
        .contentShape(Capsule())
        .contextMenu { Button(L10n.tr("Cancel dictation"), action: model.cancelRecording) }
        .accessibilityActions { Button(L10n.tr("Cancel dictation"), action: model.cancelRecording) }
        .capsuleRegion(.dictation)
    }

    @ViewBuilder private var notetakingPill: some View {
        if isSide { sideNotetakingPill } else { bottomNotetakingPill }
    }

    /// A side capsule's notetaker pill: the level meter down the capsule with a stop control under it.
    private var sideNotetakingPill: some View {
        VStack(spacing: 12) {
            Text(L10n.tr("Notetaker"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
            CapsuleWaveform(model: model, isNotetaking: isNotetaking, animated: !reduceMotion, count: 15, vertical: true)
                .frame(width: 24, height: 88)
                .background {
                    Capsule()
                        .fill(.white.opacity(0.1))
                        .frame(width: 4)
                        .allowsHitTesting(false)
                }
                .accessibilityLabel(waveformLabel)
            Button { model.meetings.stop() } label: {
                RoundedRectangle(cornerRadius: 2)
                    .fill(.white)
                    .frame(width: 9, height: 9)
                    .frame(width: 26, height: 26)
                    .background(.white.opacity(0.16), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.tr("Stop notetaker"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .frame(width: 168)
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .onTapGesture { if isMeetingRecording { model.meetings.stop() } }
        .contextMenu { Button(L10n.tr("Stop notetaker"), action: model.meetings.stop) }
        .accessibilityActions { Button(L10n.tr("Stop notetaker"), action: model.meetings.stop) }
        .capsuleRegion(.notetaker)
    }

    private var dictationPillWidth: CGFloat {
        let base: CGFloat = model.isHeldSession ? 96 : 108
        return base + (isRecording ? translationControlsWidth + 4 : 0) + (showsSendKeystroke ? 18 : 0)
    }

    private var showsSendKeystroke: Bool { model.sendKeystroke != nil && model.recordingTranslationLanguage == nil }
    private var translationControlsWidth: CGFloat { 132 }

    private var translationControls: some View {
        let selection = model.recordingTranslationLanguage ?? model.settings.preferredTranslationLanguage
        let language = TranslationLanguageChoices.name(for: selection)
        let enabled = model.recordingTranslationLanguage != nil
        let toggleLabel = enabled ? L10n.tr("Turn off translation for this dictation") : L10n.tr("Translate this dictation")
        return HStack(spacing: 4) {
            Button(action: model.toggleRecordingTranslation) {
                Image(systemName: "globe")
                    .frame(width: 24, height: 24)
                    .background(.white.opacity(enabled ? 0.24 : 0.09), in: Circle())
                    .overlay { Circle().strokeBorder(.white.opacity(enabled ? 0.6 : 0), lineWidth: 1) }
                    .contentShape(Circle())
            }
            .help(toggleLabel)
            .accessibilityLabel(toggleLabel)
            .accessibilityAddTraits(enabled ? .isSelected : [])

            Button {
                highlightedTranslationLanguage = selection
                model.showsTranslationLanguages.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(verbatim: language).lineLimit(1)
                    Image(systemName: model.showsTranslationLanguages ? "chevron.up" : "chevron.down")
                        .accessibilityHidden(true)
                }
                .frame(width: 104, height: 24)
                .background(.white.opacity(0.09), in: Capsule())
                .contentShape(Capsule())
            }
            .help(L10n.tr("Translation language"))
            .accessibilityLabel(L10n.tr("Translation language"))
            .accessibilityValue(language)
        }
    }

    // Keep language selection inside the panel so native menu tracking cannot consume shortcut release.
    private var translationLanguageList: some View {
        let selection = model.recordingTranslationLanguage ?? model.settings.preferredTranslationLanguage
        let languages = TranslationLanguageChoices.sortedLanguages
        return ScrollViewReader { proxy in
            ScrollView {
                translationLanguageRows(languages, selection: selection)
            }
            .focusable()
            .focused($translationListFocused)
            .onAppear {
                translationListFocused = true
                proxy.scrollTo(selection, anchor: .center)
            }
            .onChange(of: highlightedTranslationLanguage) { _, language in
                if let language { proxy.scrollTo(language, anchor: .center) }
            }
            .onKeyPress(keys: [.upArrow, .downArrow, .return, .escape]) { press in
                guard isRecording, model.showsTranslationLanguages else { return .ignored }
                switch press.key {
                case .escape:
                    model.showsTranslationLanguages = false
                case .return:
                    if let language = highlightedTranslationLanguage { selectTranslationLanguage(language) }
                default:
                    let index = languages.firstIndex(of: highlightedTranslationLanguage ?? selection) ?? 0
                    let offset = press.key == .upArrow ? -1 : 1
                    let nextIndex = index + offset
                    if languages.indices.contains(nextIndex) { highlightedTranslationLanguage = languages[nextIndex] }
                }
                return .handled
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
        .foregroundStyle(.white)
        .frame(width: 220, height: 150)
        .background { CapsuleGlass(cornerRadius: 14) }
        .capsuleRegion(.translationLanguages)
    }

    private func selectTranslationLanguage(_ code: String) {
        guard model.showsTranslationLanguages else { return }
        model.chooseRecordingTranslationLanguage(code)
        model.showsTranslationLanguages = false
    }

    private func translationLanguageRows(_ languages: [String], selection: String) -> some View {
        LazyVStack(spacing: 2) {
            ForEach(languages, id: \.self) { code in
                Button {
                    selectTranslationLanguage(code)
                } label: {
                    HStack {
                        Text(verbatim: TranslationLanguageChoices.name(for: code))
                        Spacer()
                        if selection == code { Image(systemName: "checkmark").accessibilityHidden(true) }
                    }
                    .padding(.horizontal, 8)
                    .frame(minHeight: 24)
                    .background(.white.opacity(highlightedTranslationLanguage == code ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(selection == code ? .isSelected : [])
            }
        }
        .padding(6)
    }

    /// The pill, its level meter and stop control along the bottom of the screen.
    private var bottomNotetakingPill: some View {
        HStack(spacing: 4) {
            CapsuleWaveform(model: model, isNotetaking: isNotetaking, animated: !reduceMotion, count: 13)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(waveformLabel)
            RoundedRectangle(cornerRadius: 2)
                .fill(.white)
                .frame(width: 7, height: 7)
                .frame(width: 18, height: 18)
                .background(.white.opacity(0.16), in: Circle())
                .frame(width: 24, height: 24)
                .accessibilityLabel(L10n.tr("Stop notetaker"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { model.meetings.stop() }
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(width: 100, height: 26)
        .contentShape(Capsule())
        .onTapGesture { if isMeetingRecording { model.meetings.stop() } }
        .contextMenu {
            Button(L10n.tr("Stop notetaker"), action: model.meetings.stop)
        }
        .accessibilityActions {
            Button(L10n.tr("Stop notetaker"), action: model.meetings.stop)
        }
        .capsuleRegion(.notetaker)
    }

    private var meetingButton: some View {
        HStack(spacing: 0) {
            Button { model.startNotetaker() } label: {
                Image(systemName: "record.circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(.white.opacity(hover.target == .notetaker ? 0.12 : 0), in: Circle())
                    .contentShape(Circle())
            }
            .accessibilityLabel(L10n.tr("Start notetaker"))
            .capsuleRegion(.notetaker)
            Button {
                if let id = model.meetings.activeMeetingID {
                    model.onShowNotetaker?(id)
                } else {
                    model.selectedPage = .meetings
                    model.onShowDashboard?()
                }
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.white.opacity(hover.target == .meetingNotes ? 1 : 0.6))
                    .frame(width: 22, height: 28)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(L10n.tr("Open meeting notes"))
            .capsuleRegion(.meetingNotes)
        }
        .buttonStyle(.plain)
        .background { CapsuleGlass(cornerRadius: 14) }
    }

    private var waveformLabel: String {
        if isNotetaking { return isMeetingRecording ? L10n.tr("Meeting audio level") : L10n.tr("Starting notetaker") }
        switch model.phase {
        case .recording: return L10n.tr("Microphone input level")
        default: return L10n.tr("Starting microphone")
        }
    }
}

private struct CapsuleCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.white.opacity(configuration.isPressed ? 0.2 : 0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Reads the live audio level in its own body so each level update redraws only the bars, not the whole capsule.
private struct CapsuleWaveform: View {
    let model: AppModel
    let isNotetaking: Bool
    let animated: Bool
    let count: Int
    var vertical = false

    var body: some View {
        Waveform(mode: mode, animated: animated, count: count, vertical: vertical, animationInterval: animationInterval)
    }

    private var animationInterval: TimeInterval? {
        !isNotetaking && model.isExtendedRecording ? DictationLimits.extendedFrameInterval : nil
    }

    private var mode: Waveform.Mode {
        if isNotetaking {
            guard model.meetings.capturing?.phase == .recording else { return .waiting }
            return .listening(VoiceLevels(values: [max(model.meetings.levels.me, model.meetings.levels.them)]))
        }
        return model.phase == .recording ? .listening(model.voiceLevels) : .waiting
    }
}

/// Seconds left before the meeting prompt closes by itself, read by VoiceOver as a sentence.
private struct MeetingPromptCountdown: View {
    let deadline: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = max(0, Int(deadline.timeIntervalSince(context.date).rounded(.up)))
            Text(verbatim: "\(seconds)s")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.6))
                .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                .animation(reduceMotion ? nil : .default, value: seconds)
                .fixedSize()
                .help(L10n.tr("Closes without recording when this reaches zero"))
                .accessibilityLabel(L10n.tr("Closes in %@ seconds without recording", String(seconds)))
        }
    }
}

private struct CapsuleCountdown: View {
    let deadline: Date
    let duration: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            GeometryReader { geometry in
                Rectangle().fill(.white.opacity(0.18))
                Rectangle().fill(.white.opacity(0.9))
                    .frame(width: geometry.size.width * (reduceMotion ? 1 : max(0, min(1, deadline.timeIntervalSince(context.date) / max(duration, 0.01)))))
            }
        }
            .frame(height: 3)
            .accessibilityHidden(true)
    }
}

private struct CapsuleGlass: View {
    var cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if reduceTransparency {
                shape.fill(Color(white: 0.09))
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(.black.opacity(0.45)) }
            }
        }
        .overlay { shape.strokeBorder(.white.opacity(contrast == .increased ? 0.6 : 0.16), lineWidth: 1) }
        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
        .allowsHitTesting(false)
    }
}

struct Waveform: View {
    enum Mode: Equatable {
        case waiting, processing
        case listening(VoiceLevels)
    }

    let mode: Mode
    let animated: Bool
    var color: Color = .white
    var count = 5
    /// A side capsule reads top to bottom, so its trace runs down the capsule instead of across it.
    var vertical = false
    /// The shortest time between frames; nil follows the display, which keeps the trace smooth.
    var animationInterval: TimeInterval?
    @State private var history = LevelHistory()

    private static let barWidth: CGFloat = 2
    private static let pitch: CGFloat = 4.5
    private static let slotDuration = 0.06
    private static let loudnessExpansion: Float = 3

    var body: some View {
        switch mode {
        case .listening(let levels) where animated:
            TimelineView(.animation(minimumInterval: animationInterval)) { context in
                scrolling(levels, at: context.date)
            }
        case .processing where animated:
            TimelineView(.animation(minimumInterval: animationInterval)) { context in
                bars(at: context.date)
            }
        default:
            bars(at: .now)
        }
    }

    /// Draws the loudest level of each recent slot as a bar, newest sliding in on the right like a recorder's trace.
    private func scrolling(_ levels: VoiceLevels, at date: Date) -> some View {
        let position = date.timeIntervalSinceReferenceDate / Self.slotDuration
        history.record(levels.value(at: date), in: Int(position), count: count + 1)
        let values = history.values
        let slide = CGFloat(1 - position.truncatingRemainder(dividingBy: 1))
        let color = color
        let runsVertically = vertical
        return Canvas { context, size in
            let span = runsVertically ? size.height : size.width
            let fade = span * 0.3
            for (index, value) in values.enumerated() {
                let along = span - Self.barWidth + (slide - CGFloat(values.count - 1 - index)) * Self.pitch
                guard along + Self.barWidth > 0, along < span else { continue }
                let loudness = pow(min(1, max(0, value)), Self.loudnessExpansion)
                let thickness = runsVertically
                    ? min(size.width, 5 + (size.width - 5) * CGFloat(loudness))
                    : Self.barWidth + (size.height - Self.barWidth) * CGFloat(loudness)
                let bar = runsVertically
                    ? CGRect(x: (size.width - thickness) / 2, y: along, width: thickness, height: Self.barWidth)
                    : CGRect(x: along, y: (size.height - thickness) / 2, width: Self.barWidth, height: thickness)
                let opacity = 0.95 * min(1, max(0, (along + Self.barWidth) / fade))
                context.fill(Path(roundedRect: bar, cornerRadius: Self.barWidth / 2), with: .color(color.opacity(opacity)))
            }
        }
        .frame(width: vertical ? 24 : CGFloat(count) * Self.pitch - (Self.pitch - Self.barWidth),
               height: vertical ? CGFloat(count) * Self.pitch - (Self.pitch - Self.barWidth) : 14)
    }

    private func bars(at date: Date) -> some View {
        let stack = vertical ? AnyLayout(VStackLayout(spacing: Self.pitch - Self.barWidth))
                             : AnyLayout(HStackLayout(spacing: Self.pitch - Self.barWidth))
        return stack {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(color.opacity(mode == .waiting ? 0.4 : 0.95))
                    .frame(width: vertical ? 3 + 9 * height(of: index, at: date) : Self.barWidth,
                           height: vertical ? Self.barWidth : 3 + 11 * height(of: index, at: date))
            }
        }
        .frame(width: vertical ? 14 : nil, height: vertical ? nil : 14)
    }

    private func height(of index: Int, at date: Date) -> CGFloat {
        let time = date.timeIntervalSinceReferenceDate
        let position = Double(index)
        let middle = Double(max(2, count) - 1) / 2
        let distance = abs(position - middle) / middle
        switch mode {
        case .waiting:
            return 0
        case .listening(let levels):
            return CGFloat(levels.value(at: date)) * (1 - 0.85 * distance * distance)
        case .processing:
            return 0.12 + 0.3 * (1 + sin(time * 6 - position * 0.75)) / 2
        }
    }
}

/// Keeps the loudest level heard in each recent time slot, oldest first; recording the same slot again only raises it.
private final class LevelHistory {
    private(set) var values: [Float] = []
    private var slot = 0

    func record(_ level: Float, in slot: Int, count: Int) {
        if values.count != count || slot < self.slot {
            values = Array(repeating: 0, count: count)
            self.slot = slot
        }
        let elapsed = min(slot - self.slot, count)
        values.removeFirst(elapsed)
        values.append(contentsOf: repeatElement(level, count: elapsed))
        values[count - 1] = max(values[count - 1], level)
        self.slot = slot
    }
}
