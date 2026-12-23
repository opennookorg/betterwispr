import AppKit
import BetterWisprCore
import SwiftUI

extension CapsulePlacement {
    /// Where the capsule would come to rest for this placement, in screen coordinates.
    @MainActor func dropZone(frame: CGRect, visibleFrame: CGRect, safeTop: CGFloat) -> CGRect {
        let slot = restsOnSide ? CGSize(width: 32, height: 96) : CGSize(width: 96, height: 32)
        let origin = CapsuleController.origin(atTop: false, placement: self, size: panelSize,
                                              frame: frame, visibleFrame: visibleFrame, safeTop: safeTop)
        let offset = pillOffset(for: slot, in: panelSize)
        return CGRect(origin: CGPoint(x: origin.x + offset.x, y: origin.y + offset.y), size: slot)
    }
}

/// A click-through sheet over one screen that marks the four places the dragged capsule can be dropped.
@MainActor
final class CapsuleDropZones {
    private let panel: NSPanel
    private var shown: (screen: CGRect, target: CapsulePlacement)?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
    }

    /// Marks the places on `screen` below the capsule's window, lighting the one a drop at `pointer` would choose.
    func show(on screen: NSScreen, pointer: CGPoint, below window: Int) {
        let target = CapsulePlacement.nearest(to: pointer, in: screen.visibleFrame)
        guard shown?.screen != screen.frame || shown?.target != target else { return }
        shown = (screen.frame, target)
        let zones = CapsulePlacement.allCases.map { placement in
            let rect = placement.dropZone(frame: screen.frame, visibleFrame: screen.visibleFrame, safeTop: screen.safeAreaInsets.top)
            // SwiftUI measures down from the top of the sheet; the screen measures up from the bottom.
            return (placement, rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
                .applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: screen.frame.height)))
        }
        panel.contentView = NSHostingView(rootView: CapsuleDropZonesView(zones: zones, target: target))
        panel.setFrame(screen.frame, display: true)
        panel.order(.below, relativeTo: window)
    }

    func hide() {
        shown = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }
}

private struct CapsuleDropZonesView: View {
    let zones: [(CapsulePlacement, CGRect)]
    let target: CapsulePlacement

    var body: some View {
        ZStack {
            ForEach(zones, id: \.0) { placement, rect in
                let isTarget = placement == target
                // A dark fill under a light outline stays visible over both light and dark windows.
                Capsule()
                    .fill(isTarget ? Color.accentColor.opacity(0.85) : Color.black.opacity(0.45))
                    .overlay {
                        Capsule().strokeBorder(.white.opacity(isTarget ? 1 : 0.8),
                                               style: StrokeStyle(lineWidth: isTarget ? 2.5 : 1.5, dash: isTarget ? [] : [5, 4]))
                    }
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                if isTarget {
                    label(for: placement, beside: rect)
                }
            }
        }
    }

    /// The target's name, set inward from the screen edge so it is never cut off.
    private func label(for placement: CapsulePlacement, beside rect: CGRect) -> some View {
        let dx: CGFloat = placement == .leftEdge ? 90 : placement == .rightEdge ? -90 : 0
        let dy: CGFloat = placement.restsOnSide ? 0 : placement.restsAtTop ? 34 : -34
        return Text(placement.title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.8), in: Capsule())
            .position(x: rect.midX + dx, y: rect.midY + dy)
    }
}
