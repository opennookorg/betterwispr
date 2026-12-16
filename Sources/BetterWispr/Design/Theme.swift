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

/// Rows separated by inset hairlines inside one rounded card, like a grouped list.
struct GroupCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.cardFill)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.cardStroke))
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

    /// A 16-point copy of the app's icon, sized for a menu item.
    static func menuIcon(for bundleID: String?) -> NSImage? {
        guard let icon = icon(for: bundleID), let copy = icon.copy() as? NSImage else { return nil }
        copy.size = NSSize(width: 16, height: 16)
        return copy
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
            .background(.cardFill, in: .rect(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.cardStroke))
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
        PageColumn(spacing: 22) {
            ForEach(sections: configuration.content) { section in
                VStack(alignment: .leading, spacing: 7) {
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
    static let ui = Animation.smooth(duration: 0.3)
}

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.cardFill, in: .rect(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.cardStroke))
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

/// A localized sentence that draws its `%@` placeholder as the trigger's key cap.
struct ShortcutSentence: View {
    let format: String
    let label: String
    let spoken: String
    var spacing: CGFloat = 4

    var body: some View {
        if let marker = format.range(of: "%@") {
            HStack(spacing: spacing) {
                part(format[..<marker.lowerBound])
                KeyCap(label: label, spoken: spoken)
                part(format[marker.upperBound...])
            }
        } else {
            Text(verbatim: format)
        }
    }

    @ViewBuilder private func part(_ text: Substring) -> some View {
        let text = text.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty { Text(verbatim: text) }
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

struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        LabeledContent {
            if granted {
                Label {
                    Text(L10n.tr("Allowed"))
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                .foregroundStyle(.secondary)
            } else {
                Button(L10n.tr("Allow…"), action: action)
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

func durationLabel(_ duration: TimeInterval) -> String {
    let seconds = max(0, Int(duration))
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}
