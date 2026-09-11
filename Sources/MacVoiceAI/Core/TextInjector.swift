import AppKit
import ApplicationServices
import Carbon

@MainActor
public final class TextInjector {
    public static let shared = TextInjector()

    /// 記錄使用者在開啟語音輸入時的前台應用程式
    public var targetApp: NSRunningApplication?
    public var targetAppName: String = ""

    private init() {
        // 全時追蹤使用者最新啟用的第三方應用程式
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                   let bid = app.bundleIdentifier,
                   bid != Bundle.main.bundleIdentifier {
                    self.targetApp = app
                    self.targetAppName = app.localizedName ?? ""
                }
            }
        }
        captureTargetApp()
    }

    /// 鎖定當前聚焦的目標應用程式
    public func captureTargetApp() {
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           let bid = frontmost.bundleIdentifier,
           bid != Bundle.main.bundleIdentifier {
            self.targetApp = frontmost
            self.targetAppName = frontmost.localizedName ?? ""
        }
    }

    /// 檢查並引導使用者開啟 macOS 輔助使用權限
    @discardableResult
    public nonisolated static func checkAccessibilityPermission(prompt: Bool = false) -> Bool {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt]
        return AXIsProcessTrustedWithOptions(options)
    }

    /// 核心文字注入方法：原生 AX 直接注入 ➜ 備援純淨 Cmd+V
    public func inject(text: String, completion: (() -> Void)? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion?()
            return
        }

        // 0. 關鍵防線：無條件第一時間寫入系統剪貼簿（確保隨手按 ⌘V 即可貼出）
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(trimmed, forType: .string)

        // 確保目標 App 處於前景活躍狀態
        if let app = targetApp, !app.isTerminated {
            app.activate(options: .activateIgnoringOtherApps)
        }

        // 方案 1：優先嘗試 macOS 原生 Accessibility 直接將文字寫入游標處
        if tryDirectAccessibilityInjection(text: trimmed) {
            completion?()
            return
        }

        // 方案 2：若目標輸入框未開放 AXSelectedText，採用純淨獨立 Cmd+V 注入
        fallbackPasteboardInjection(text: trimmed, completion: completion)
    }

    /// 第一軌：透過 Accessibility 直接將文字置換進游標位置（零延遲、不佔剪貼簿）
    private func tryDirectAccessibilityInjection(text: String) -> Bool {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedElementValue: AnyObject?
        let copyResult = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedElementValue)

        guard copyResult == .success, let focusedElement = focusedElementValue else {
            return false
        }

        let element = focusedElement as! AXUIElement
        let setResult = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFTypeRef)
        return setResult == .success
    }

    /// 第二軌：純淨 Command+V 模擬貼上（徹底消除實體修飾鍵干擾）
    private func fallbackPasteboardInjection(text: String, completion: (() -> Void)? = nil) {
        // 1. 寫入系統剪貼簿
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        // 2. 短暫延遲 120ms 確保目標 App 取得輸入事件焦點
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            self.executeCleanCmdV()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                completion?()
            }
        }
    }

    /// 發送乾淨獨立的 ⌘ + V 按鍵事件
    private func executeCleanCmdV() {
        let vKeyCode: CGKeyCode = 0x09 // 'v' 鍵

        // 使用 hidSystemState 避免繼承實體鍵盤上可能尚未釋放的 Control/Option 等修飾鍵
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false) else {
            return
        }

        // 強制只設置 Command 旗標，杜絕 Control+Cmd+V 污染
        keyDown.flags = .maskCommand
        keyUp.flags = []

        // 發送按下
        keyDown.post(tap: .cgSessionEventTap)
        // 維持 25ms 物理按鍵時長
        usleep(25_000)
        // 發送釋放
        keyUp.post(tap: .cgSessionEventTap)
    }
}
