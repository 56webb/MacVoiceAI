import AppKit
import SwiftUI

private final class NonActivatingClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        ClipboardManager.shared.hideClipboardWindow()
    }
}

@MainActor
public final class ClipboardWindowController: NSObject {
    public static let shared = ClipboardWindowController()

    private var panel: NSPanel?

    private override init() {
        super.init()
    }

    public func showWindow() {
        if panel == nil {
            let contentView = ClipboardView()
            let hostingController = NSHostingController(rootView: contentView)

            let p = NonActivatingClipboardPanel(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )

            p.contentViewController = hostingController
            p.isOpaque = false
            p.backgroundColor = .clear
            p.level = .floating
            p.hasShadow = true
            p.isMovableByWindowBackground = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            self.panel = p
        }

        if let screen = NSScreen.main {
            let screenRect = screen.visibleFrame
            let x = screenRect.midX - 240
            let y = screenRect.midY - 210
            panel?.setFrameOrigin(NSPoint(x: x, y: y))
        }

        panel?.makeKeyAndOrderFront(nil)
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    public func hideWindow() {
        panel?.orderOut(nil)
    }
}
