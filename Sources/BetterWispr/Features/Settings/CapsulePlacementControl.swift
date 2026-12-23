import BetterWisprCore
import SwiftUI

/// Small screens showing where the capsule will rest, laid out like the screen itself; picking one moves the live capsule at once.
struct CapsulePlacementControl: View {
    @Binding var placement: CapsulePlacement

    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow {
                option(.topLeft)
                option(.topCenter)
                option(.topRight)
            }
            GridRow {
                option(.leftEdge)
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                option(.rightEdge)
            }
            GridRow {
                option(.bottomLeft)
                option(.bottomCenter)
                option(.bottomRight)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tr("Capsule position"))
    }

    private func option(_ option: CapsulePlacement) -> some View {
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

private struct PlacementPreview: View {
    let placement: CapsulePlacement
    let isSelected: Bool

    private var tint: Color { isSelected ? .accentColor : .secondary.opacity(0.55) }

    var body: some View {
        ZStack(alignment: placement.alignment) {
            Color.clear
            Capsule()
                .fill(tint)
                .frame(width: placement.restsOnSide ? 5 : 18, height: placement.restsOnSide ? 18 : 5)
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
