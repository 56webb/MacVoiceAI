import AppKit
import SwiftUI
import Combine

private final class FloatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool {
        return true
    }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        AppState.shared.cancelDictation()
    }

    override func keyDown(with event: NSEvent) {
        // 按下 ESC 鍵 (keyCode 53) 取消
        if event.keyCode == 53 {
            AppState.shared.cancelDictation()
            return
        }

        // 按下 Enter 鍵 (keyCode 36)
        if event.keyCode == 36 && AppState.shared.enterToSubmitEnabled {
            if AppState.shared.speechEngine.isRecording {
                AppState.shared.stopDictation()
                return
            } else if AppState.shared.isPendingPaste {
                AppState.shared.confirmAndInject()
                return
            } else if AppState.shared.isReviewingAI && event.modifierFlags.contains(.command) {
                // 在 AI 審閱時支援 Command + Enter 送出
                AppState.shared.confirmAIPaste()
                return
            }
        }
        super.keyDown(with: event)
    }
}

@MainActor
public final class FloatingHUDController: NSObject {
    public static let shared = FloatingHUDController()

    private var panel: NSPanel?
    private var localKeyMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    private override init() {
        super.init()
        setupLocalKeyMonitor()
        setupOpacityObserver()
    }

    private func setupOpacityObserver() {
        AppState.shared.$hudOpacity
            .receive(on: DispatchQueue.main)
            .sink { [weak self] opacity in
                self?.panel?.alphaValue = CGFloat(max(0.2, min(1.0, opacity)))
            }
            .store(in: &cancellables)
    }

    private func setupLocalKeyMonitor() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // 若 HUD 正在顯示且按下 Enter
            if AppState.shared.showFloatingHUD && event.keyCode == 36 && AppState.shared.enterToSubmitEnabled {
                if AppState.shared.speechEngine.isRecording {
                    AppState.shared.stopDictation()
                    return nil
                } else if AppState.shared.isPendingPaste {
                    AppState.shared.confirmAndInject()
                    return nil
                } else if AppState.shared.isReviewingAI && event.modifierFlags.contains(.command) {
                    AppState.shared.confirmAIPaste()
                    return nil
                }
            }
            return event
        }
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
            p.alphaValue = CGFloat(max(0.2, min(1.0, AppState.shared.hudOpacity)))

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
