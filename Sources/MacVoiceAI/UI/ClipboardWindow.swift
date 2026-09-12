import AppKit
import SwiftUI

/// 專用非主程式奪取面板（允許 Key 輸入以便搜尋，支援鍵盤上下方向鍵導航與 Enter 貼出）
private final class NonActivatingClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        ClipboardManager.shared.hideClipboardWindow()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            switch event.keyCode {
            case 125: // Down Arrow (↓)
                ClipboardManager.shared.onRequestMoveDown?()
                return
            case 126: // Up Arrow (↑)
                ClipboardManager.shared.onRequestMoveUp?()
                return
            case 36, 76: // Enter / Return / Keypad Enter (↵)
                ClipboardManager.shared.onPasteCurrentSelection?()
                return
            case 53: // ESC
                ClipboardManager.shared.hideClipboardWindow()
                return
            default:
                break
            }
        }
        super.sendEvent(event)
    }
}

/// 智慧剪貼簿視窗控制器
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
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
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
            let x = screenRect.midX - 260
            let y = screenRect.midY - 230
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
