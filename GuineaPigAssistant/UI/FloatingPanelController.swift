import AppKit
import SwiftUI

@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    private let panel: FloatingPanel
    private let assistantService = AssistantService()
    private static let panelSize = CGSize(width: 380, height: 600)

    override init() {
        panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: Self.panelSize))
        super.init()
        panel.delegate = self
        panel.contentView = NSHostingView(
            rootView: ContentView().environmentObject(assistantService)
        )
    }

    func toggle(relativeTo button: NSButton?) {
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            positionPanel(relativeTo: button)
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func positionPanel(relativeTo button: NSButton?) {
        guard let button, let buttonWindow = button.window else {
            panel.center()
            return
        }
        let buttonRectInWindow = button.convert(button.bounds, to: nil)
        let buttonRectOnScreen = buttonWindow.convertToScreen(buttonRectInWindow)

        var x = buttonRectOnScreen.midX - Self.panelSize.width / 2
        let y = buttonRectOnScreen.minY - Self.panelSize.height - 8

        if let screen = NSScreen.main {
            let visibleFrame = screen.visibleFrame
            x = max(visibleFrame.minX + 8, min(x, visibleFrame.maxX - Self.panelSize.width - 8))
        }

        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}
