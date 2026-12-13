import AppKit
import SwiftUI

extension Workbench {
    /// Use the visible desktop, excluding the menu bar and Dock, without entering a Space.
    func toggleZoom(animate: Bool = true) {
        guard let window, let screen = window.screen, !window.styleMask.contains(.fullScreen) else { return }
        let frame = window.frame, visible = screen.visibleFrame
        let fills =
            abs(frame.minX - visible.minX) < 2 && abs(frame.minY - visible.minY) < 2
            && abs(frame.width - visible.width) < 2 && abs(frame.height - visible.height) < 2
        let target: NSRect
        if fills {
            let width = max(window.minSize.width, min(1440, visible.width * 0.86))
            let height = max(window.minSize.height, min(900, visible.height * 0.87))
            let defaultFrame = visible.insetBy(
                dx: max(0, (visible.width - width) / 2), dy: max(0, (visible.height - height) / 2))
            let prior = restoreFrame ?? defaultFrame
            target = window.constrainFrameRect(prior, to: screen)
            restoreFrame = nil
        } else {
            restoreFrame = frame
            target = visible
        }
        window.setFrame(target, display: true, animate: animate)
    }
}

struct TitleBarSurface: NSViewRepresentable {
    let w: Workbench
    final class DragArea: NSView {
        weak var w: Workbench?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount.isMultiple(of: 2) { w?.toggleZoom() } else { window?.performDrag(with: event) }
        }
    }
    func makeNSView(context: Context) -> DragArea { let v = DragArea(); v.w = w; return v }
    func updateNSView(_ nsView: DragArea, context: Context) {}
}
