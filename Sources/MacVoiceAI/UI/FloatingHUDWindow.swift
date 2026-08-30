import AppKit
import SwiftUI

private final class FloatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool {
        // 當使用者進入 AI 成果編輯狀態時，允許獲得鍵盤焦點打字；錄音時不搶焦點
        return AppState.shared.isReviewingAI
    }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        AppState.shared.cancelDictation()
    }
}

@MainActor
public final class FloatingHUDController: NSObject {
    public static let shared = FloatingHUDController()

    private var panel: NSPanel?

    private override init() {
        super.init()
    }

    public func showHUD() {
        if panel == nil {
            let contentView = FloatingHUDView(appState: AppState.shared)
            let hostingController = NSHostingController(rootView: contentView)

            let p = FloatingHUDPanel(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 260),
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
            let y = screenRect.minY + 120
            panel?.setFrameOrigin(NSPoint(x: x, y: y))
        }

        panel?.orderFrontRegardless()
    }

    public func hideHUD() {
        panel?.orderOut(nil)
    }
}
