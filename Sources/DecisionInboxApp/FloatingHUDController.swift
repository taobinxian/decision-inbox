import AppKit
import SwiftUI

final class NonActivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class FloatingHUDController {
    private let panel: NonActivatingHUDPanel
    private let hostingView: FirstMouseHostingView<FloatingHUDStackView>
    private weak var state: AppState?

    init(state: AppState, onOpenInbox: @escaping () -> Void) {
        self.state = state
        let rootView = FloatingHUDStackView(state: state, onOpenInbox: onOpenInbox)
        self.hostingView = FirstMouseHostingView(rootView: rootView)

        let panel = NonActivatingHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 364, height: 180),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.isMovableByWindowBackground = false
        panel.contentView = hostingView
        self.panel = panel
    }

    func update(entries: [HUDEntry]) {
        if entries.isEmpty {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                panel.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    if self?.state?.hudEntries.isEmpty == true {
                        self?.panel.orderOut(nil)
                    }
                }
            }
            return
        }

        hostingView.layoutSubtreeIfNeeded()
        let fitted = hostingView.fittingSize
        let width = max(364, fitted.width)
        let height = max(120, min(580, fitted.height))

        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = visible.maxX - width - 10
        let y = visible.maxY - height - 8
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)

        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                panel.animator().alphaValue = 1
            }
        }
    }

    func hide() {
        panel.orderOut(nil)
    }
}
