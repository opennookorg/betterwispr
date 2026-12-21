import BetterWisprCore
import SwiftUI

/// Five small screens showing where the capsule will rest; picking one moves the live capsule at once.
struct CapsulePlacementControl: View {
    @Binding var placement: CapsulePlacement

    var body: some View {
        HStack(spacing: 6) {
            ForEach(CapsulePlacement.allCases, id: \.self) { option in
                Button {
                    placement = option
                } label: {
                    PlacementPreview(placement: option, isSelected: option == placement)
                }
                .buttonStyle(.plain)
                .help(option.title)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(option == placement ? [.isSelected] : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tr("Capsule position"))
    }
}

private struct PlacementPreview: View {
    let placement: CapsulePlacement
    let isSelected: Bool

    private var tint: Color { isSelected ? .accentColor : .secondary.opacity(0.55) }

    var body: some View {
        ZStack(alignment: placement.alignment) {
            Color.clear
            Capsule()
                .fill(tint)
                .frame(width: placement.restsAtBottom ? 18 : 5, height: placement.restsAtBottom ? 5 : 18)
                .padding(3.5)
        }
        .frame(width: 46, height: 32)
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.16), lineWidth: isSelected ? 1.5 : 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .animation(.easeOut(duration: 0.15), value: isSelected)
    }
}
