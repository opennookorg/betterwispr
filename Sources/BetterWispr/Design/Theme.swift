import AppKit
import BetterWisprCore
import SwiftUI

struct SymbolTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    @Entry var appTheme: AppTheme = .system
}

extension NSAppearance {
    /// Whether Increase Contrast is on. A theme that assigns an appearance itself keeps that appearance's plain name, so the workspace setting has to answer too.
    var prefersHighContrast: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            || [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
                .accessibilityHighContrastVibrantLight, .accessibilityHighContrastVibrantDark].contains(name)
    }

    var isDark: Bool { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

extension Color {
    fileprivate static let systemCardFill = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.isDark { return NSColor(srgbRed: 42 / 255, green: 42 / 255, blue: 44 / 255, alpha: 1) }
        return appearance.prefersHighContrast ? NSColor(srgbRed: 236 / 255, green: 236 / 255, blue: 236 / 255, alpha: 1) : .white
    })
    /// The soft grey behind main-window cards, like System Settings and Music.
    fileprivate static let systemPageFill = Color(nsColor: NSColor(name: nil) { appearance in
        return switch (appearance.isDark, appearance.prefersHighContrast) {
        case (true, true): NSColor(srgbRed: 20 / 255, green: 20 / 255, blue: 20 / 255, alpha: 1)
        case (true, false): NSColor(srgbRed: 30 / 255, green: 30 / 255, blue: 30 / 255, alpha: 1)
        case (false, true): NSColor(srgbRed: 226 / 255, green: 226 / 255, blue: 230 / 255, alpha: 1)
        case (false, false): NSColor(srgbRed: 245 / 255, green: 245 / 255, blue: 247 / 255, alpha: 1)
        }
    })
    /// Card borders stay visible with Increase Contrast on, where the 8% hairline is too faint.
    static let cardStroke = Color(nsColor: NSColor(name: nil) { appearance in
        let base: NSColor = appearance.isDark ? .white : .black
        return base.withAlphaComponent(appearance.prefersHighContrast ? 0.24 : 0.08)
    })
    static let creamPage = Color(red: 248 / 255, green: 245 / 255, blue: 238 / 255)
    static let creamCard = Color(red: 255 / 255, green: 253 / 255, blue: 248 / 255)
}

struct ThemedFill: ShapeStyle {
    let standard: Color
    let cream: Color

    func resolve(in environment: EnvironmentValues) -> Color {
        environment.appTheme == .cream ? cream : standard
    }
}

extension ShapeStyle where Self == ThemedFill {
    static var cardFill: ThemedFill { ThemedFill(standard: .systemCardFill, cream: .creamCard) }
    static var pageFill: ThemedFill { ThemedFill(standard: .systemPageFill, cream: .creamPage) }
}

struct ThemedPage: ViewModifier {
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(theme == .cream ? .hidden : .automatic)
            .background(theme == .cream ? Color.creamPage : .clear)
    }
}

/// Main-window pages: cards on a soft grey page in every theme.
struct MainPage: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(.pageFill)
    }
}

/// Lays out main-window content in one centred column, as in the design.
struct PageColumn<Content: View>: View {
    var spacing: CGFloat = 24
    var maxWidth: CGFloat = 760
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) { content }
                .padding(.horizontal, 28)
                .padding(.top, 22)
                .padding(.bottom, 40)
                .frame(maxWidth: maxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
    }
}

extension View {
    /// The filled, hairline-bordered surface behind every card and field on a page.
    func cardSurface(cornerRadius: CGFloat = 12, stroke: Color = .cardStroke) -> some View {
        background(.cardFill, in: .rect(cornerRadius: cornerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(stroke))
    }
}

/// Rows separated by inset hairlines inside one rounded card, like a grouped list.
struct GroupCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            .cardSurface()
    }
}

/// A small coloured label such as "In use" or "Learned".
struct TagChip: View {
    let title: String
    var color: Color = .secondary

    var body: some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.13), in: Capsule())
    }
}

/// The icon of the app a dictation went to, or a neutral waveform tile when unknown.
struct AppIconView: View {
    let bundleID: String?
    var size: CGFloat = 28
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: "waveform")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: size * 0.86, height: size * 0.86)
                    .background(Color.accentColor.gradient, in: .rect(cornerRadius: size * 0.22, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: bundleID) { icon = AppIconCache.icon(for: bundleID) }
    }
}

@MainActor enum AppIconCache {
    private static var icons: [String: NSImage] = [:]
    private static var names: [String: String] = [:]

    static func icon(for bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let icon = icons[bundleID] { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundleID] = icon
        return icon
    }

    static func name(for bundleID: String?) -> String? {
        guard let bundleID else { return nil }
        if let name = names[bundleID] { return name }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        names[bundleID] = name
        return name
    }
}

/// A search field that sits on the page, as in the design, rather than in the toolbar.
struct PageSearchField<Accessory: View>: View {
    let prompt: String
    @Binding var text: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(prompt, text: $text)
                    .textFieldStyle(.plain)
                if !text.isEmpty {
                    Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.tertiary)
                        .accessibilityLabel(L10n.tr("Clear"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .cardSurface(cornerRadius: 8)
            accessory
        }
    }
}

extension PageSearchField where Accessory == EmptyView {
    init(prompt: String, text: Binding<String>) {
        self.init(prompt: prompt, text: text) { EmptyView() }
    }
}

/// Draws a Form as white cards on the grey page, matching the rest of the main window.
/// Section APIs need macOS 15; macOS 14 keeps the system grouped form.
struct CardFormStyleModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.formStyle(CardFormStyle())
        } else {
            content.formStyle(.grouped).modifier(MainPage())
        }
    }
}

extension View {
    func cardFormStyle() -> some View { modifier(CardFormStyleModifier()) }
}

@available(macOS 15, *)
private struct CardFormStyle: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        PageColumn {
            ForEach(sections: configuration.content) { section in
                VStack(alignment: .leading, spacing: 8) {
                    if !section.header.isEmpty {
                        section.header
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .accessibilityAddTraits(.isHeader)
                    }
                    if !section.content.isEmpty {
                        GroupCard {
                            ForEach(subviews: section.content) { row in
                                if row.id != section.content.first?.id {
                                    Divider().padding(.leading, 14)
                                }
                                row
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                            }
                        }
                    }
                    if !section.footer.isEmpty {
                        section.footer
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 4)
                    }
                }
            }
        }
        .toggleStyle(.switch)
        .labeledContentStyle(CardRowStyle())
    }
}

/// Title and caption on the left, the control on the right, as in a grouped form.
@available(macOS 15, *)
private struct CardRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Group(subviews: configuration.label) { parts in
                    ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                        if index == 0 {
                            part
                        } else {
                            part.font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) { configuration.content }
                .fixedSize()
        }
    }
}

extension Animation {
    /// The app's standard motion, or none while Reduce Motion is on.
    static var ui: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .smooth(duration: 0.3)
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .cardSurface()
    }
}

/// The round coloured symbol that starts a hero card.
struct HeroBadge: View {
    static let size: CGFloat = 58
    let symbol: String
    let color: Color
    var isActive = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(.white)
            .symbolEffect(.variableColor.iterative, isActive: isActive)
            .frame(width: Self.size, height: Self.size)
            .background(color.gradient, in: Circle())
            .shadow(color: color.opacity(0.3), radius: 8, y: 3)
            .accessibilityHidden(true)
    }
}

/// The large card that opens a page. Its actions move under the text when the card is too narrow for both.
struct HeroCard<Badge: View, Content: View, Actions: View>: View {
    var stroke = Color.cardStroke
    @ViewBuilder let badge: Badge
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions
    private let spacing: CGFloat = 18

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: spacing) {
                badge
                text.frame(minWidth: 260, idealWidth: 260, maxWidth: .infinity, alignment: .leading)
                HStack(spacing: spacing) { actions }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: spacing) {
                    badge
                    text.frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: spacing) { actions }
                    .padding(.leading, HeroBadge.size + spacing)
            }
        }
        .padding(20)
        .cardSurface(stroke: stroke)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 6) { content }
    }
}

extension Font {
    static let heroTitle = Font.system(size: 19, weight: .semibold)
}

/// A button label as wide as its widest state, so the button doesn't resize when its state changes.
struct SteadyLabel: View {
    let states: [(title: String, symbol: String)]
    let current: Int

    var body: some View {
        ZStack {
            ForEach(states.indices, id: \.self) { index in
                Label(states[index].title, systemImage: states[index].symbol)
                    .labelStyle(.titleAndIcon)
                    .opacity(index == current ? 1 : 0)
                    .accessibilityHidden(index != current)
            }
        }
    }
}

/// A dismissible notice across the top of a page.
struct MessageBanner: View {
    @Binding var message: String?
    let dismissal: String

    var body: some View {
        if let message {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).textSelection(.enabled)
                Spacer(minLength: 0)
                Button { self.message = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(dismissal)
            }
            .font(.callout)
            .padding(12)
            .background(.orange.opacity(0.1))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// A saved note or transcript in a list, which opens when clicked.
struct DocumentRow<Detail: View>: View {
    let symbol: String
    let color: Color
    let title: String
    let date: Date
    let open: () -> Void
    @ViewBuilder let detail: Detail
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            SymbolTile(symbol: symbol, color: color, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium).lineLimit(1)
                detail
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(date.formatted(date: .omitted, time: .shortened))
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
        .animation(.ui, value: hovering)
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, open)
    }
}

struct SectionHeader<Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            accessory
        }
        .padding(.horizontal, 4)
    }
}

extension SectionHeader where Accessory == EmptyView {
    init(_ title: String) {
        self.init(title: title) { EmptyView() }
    }
}

/// Small borderless link that moves to another page, e.g. "View all ›".
struct PageLink: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(title)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
            }
            .font(.callout)
            .foregroundStyle(hovering ? .primary : .secondary)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.ui, value: hovering)
    }
}

struct KeyCap: View {
    let label: String
    let spoken: String

    var body: some View {
        Text(label)
            .font(.callout.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.07), in: .rect(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            .accessibilityLabel(spoken)
    }
}

/// A localized sentence that draws its `%@` placeholder as the trigger's key cap and wraps like text.
struct ShortcutSentence: View {
    let format: String
    let label: String
    let spoken: String
    var spacing: CGFloat = 4
    @Environment(\.multilineTextAlignment) private var alignment

    var body: some View {
        WordFlow(spacing: spacing, isCentered: alignment == .center) {
            ForEach(Array(format.split(separator: " ").enumerated()), id: \.offset) { _, word in
                if let marker = word.range(of: "%@") {
                    HStack(spacing: 0) {
                        Text(verbatim: String(word[..<marker.lowerBound]))
                        KeyCap(label: label, spoken: spoken).fixedSize()
                        Text(verbatim: String(word[marker.upperBound...]))
                    }
                } else {
                    Text(verbatim: String(word))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(format.replacingOccurrences(of: "%@", with: spoken))
        .accessibilityAddTraits(.isStaticText)
    }
}

/// Places its views one after another and starts a new line when the next one doesn't fit.
struct WordFlow: Layout {
    let spacing: CGFloat
    var isCentered = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(of: subviews.map { $0.sizeThatFits(.unspecified) }, in: proposal.width ?? .infinity)
        return CGSize(width: lines.map(\.width).max() ?? 0, height: lines.map(\.height).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        for line in lines(of: sizes, in: bounds.width) {
            var x = bounds.minX + (isCentered ? (bounds.width - line.width) / 2 : 0)
            for index in line.indices {
                subviews[index].place(at: CGPoint(x: x, y: y + line.height / 2), anchor: .leading, proposal: .unspecified)
                x += sizes[index].width + spacing
            }
            y += line.height
        }
    }

    struct Line: Equatable {
        var indices: Range<Int>
        var width: CGFloat
        var height: CGFloat
    }

    func lines(of sizes: [CGSize], in width: CGFloat) -> [Line] {
        var lines: [Line] = []
        for (index, size) in sizes.enumerated() {
            if let line = lines.last, line.width + spacing + size.width <= width + 0.5 {
                lines[lines.count - 1] = Line(indices: line.indices.lowerBound..<index + 1,
                                              width: line.width + spacing + size.width, height: max(line.height, size.height))
            } else {
                lines.append(Line(indices: index..<index + 1, width: size.width, height: size.height))
            }
        }
        return lines
    }
}

/// Gives custom buttons an immediate press response; reduced motion keeps only the dimming.
struct PressableButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.smooth(duration: 0.15), value: configuration.isPressed)
    }
}

/// A green check beside a short state such as "Allowed" or "Ready".
struct GrantedLabel: View {
    let title: String

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
        .foregroundStyle(.secondary)
    }
}

struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        LabeledContent {
            if granted {
                GrantedLabel(title: L10n.tr("Allowed"))
            } else {
                Button(L10n.tr("Allow…"), action: action)
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

/// A model download's progress, or why it stopped.
struct InstallationStatus: View {
    let installation: ModelInstallation

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if installation.failure == nil { ProgressView(value: installation.progress) }
            Text(installation.failure.map { L10n.tr("Download stopped: %@", String($0)) } ?? installation.progressLabel)
                .font(.caption.monospacedDigit())
                .foregroundStyle(installation.failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
        }
    }
}

func durationLabel(_ duration: TimeInterval) -> String {
    let seconds = max(0, Int(duration))
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}
