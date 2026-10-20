import AppKit
import SwiftUI

/// 剪貼簿面板：↑↓ 選擇、↵ 貼上、1–9 一鍵貼上、Space 預覽、ESC 關閉
private final class NonActivatingClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        if ClipboardManager.shared.previewEntry != nil {
            ClipboardManager.shared.dismissPreview()
        } else {
            ClipboardManager.shared.hideClipboardWindow()
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            // ESC 優先於文字框：搜尋框是 first responder 時，系統會把 ESC 當成結束編輯而吞掉
            if event.keyCode == 53,
               event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                if ClipboardManager.shared.previewEntry != nil {
                    ClipboardManager.shared.dismissPreview()
                } else {
                    ClipboardManager.shared.hideClipboardWindow()
                }
                return
            }

            // 搜尋／新增文字框編輯中：不要攔截數字鍵
            if isEditingTextField {
                super.sendEvent(event)
                return
            }

            // 預覽開啟時：↵ 貼上預覽項目
            if ClipboardManager.shared.previewEntry != nil {
                switch event.keyCode {
                case 36, 76: // Enter
                    if let entry = ClipboardManager.shared.previewEntry {
                        ClipboardManager.shared.pasteEntry(entry)
                    }
                    return
                default:
                    break
                }
            }

            switch event.keyCode {
            case 125: // ↓
                ClipboardManager.shared.onRequestMoveDown?()
                return
            case 126: // ↑
                ClipboardManager.shared.onRequestMoveUp?()
                return
            case 36, 76: // Enter
                ClipboardManager.shared.onPasteCurrentSelection?()
                return
            case 49: // Space → 預覽選中項
                ClipboardManager.shared.onRequestPreviewSelection?()
                return
            default:
                if let number = Self.numberFromKeyCode(event.keyCode) {
                    ClipboardManager.shared.onPasteByNumber?(number)
                    return
                }
            }
        }
        super.sendEvent(event)
    }

    private var isEditingTextField: Bool {
        guard let fr = firstResponder else { return false }
        if fr is NSTextView { return true }
        let name = String(describing: type(of: fr))
        return name.contains("FieldEditor") || name.contains("TextView")
    }

    /// 主鍵盤與數字鍵盤 1–9 → 回傳 1...9
    private static func numberFromKeyCode(_ keyCode: UInt16) -> Int? {
        switch keyCode {
        case 18: return 1   // 1
        case 19: return 2
        case 20: return 3
        case 21: return 4
        case 23: return 5
        case 22: return 6
        case 26: return 7
        case 28: return 8
        case 25: return 9
        case 83: return 1   // keypad
        case 84: return 2
        case 85: return 3
        case 86: return 4
        case 87: return 5
        case 88: return 6
        case 89: return 7
        case 91: return 8
        case 92: return 9
        default: return nil
        }
    }
}

@MainActor
public final class ClipboardWindowController: NSObject {
    public static let shared = ClipboardWindowController()

    private var panel: NSPanel?
    private var escLocalMonitor: Any?
    private var escGlobalMonitor: Any?

    private override init() {
        super.init()
    }

    public func showWindow() {
        if panel == nil {
            let contentView = ClipboardView()
            let hostingController = NSHostingController(rootView: contentView)

            let p = NonActivatingClipboardPanel(
                contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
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
            // NSPanel 預設 becomesKeyOnlyIfNeeded = true，makeKey 不會真的拿到鍵盤，ESC 會送到別的 App
            p.becomesKeyOnlyIfNeeded = false

            self.panel = p
        }

        if let screen = NSScreen.main {
            let screenRect = screen.visibleFrame
            let x = screenRect.midX - 320
            let y = screenRect.midY - 260
            panel?.setFrameOrigin(NSPoint(x: x, y: y))
        }

        startEscMonitor()
        panel?.makeKeyAndOrderFront(nil)
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    public func hideWindow() {
        stopEscMonitor()
        panel?.orderOut(nil)
    }

    /// 面板沒成為 key window 時，ESC 不會進 sendEvent；用監聽補上
    private func startEscMonitor() {
        stopEscMonitor()

        escGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
            _ = Self.handleEsc(event)
        }
        escLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            Self.handleEsc(event) ? nil : event
        }
    }

    private func stopEscMonitor() {
        if let escGlobalMonitor {
            NSEvent.removeMonitor(escGlobalMonitor)
            self.escGlobalMonitor = nil
        }
        if let escLocalMonitor {
            NSEvent.removeMonitor(escLocalMonitor)
            self.escLocalMonitor = nil
        }
    }

    /// 回傳 true 表示已處理，呼叫端應吞掉這個按鍵
    private static func handleEsc(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53,
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
              ClipboardManager.shared.isClipboardWindowVisible else {
            return false
        }
        Task { @MainActor in
            guard ClipboardManager.shared.isClipboardWindowVisible else { return }
            if ClipboardManager.shared.previewEntry != nil {
                ClipboardManager.shared.dismissPreview()
            } else {
                ClipboardManager.shared.hideClipboardWindow()
            }
        }
        return true
    }
}
