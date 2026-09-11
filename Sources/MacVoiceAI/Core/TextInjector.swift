import AppKit
import ApplicationServices
import Carbon

@MainActor
public final class TextInjector {
    public static let shared = TextInjector()

    /// 記錄使用者在開啟語音輸入前的前景焦點應用程式
    public var previousApp: NSRunningApplication?
    public var previousAppName: String = ""

    private init() {
        // 全時追蹤使用者最新切換的第三方應用程式，確保焦點鎖定永遠準確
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
                    self.previousApp = app
                    self.previousAppName = app.localizedName ?? ""
                }
            }
        }
        captureTargetApp()
    }

    /// 記錄當前使用者正在使用的應用程式
    public func captureTargetApp() {
        let frontmost = NSWorkspace.shared.frontmostApplication
        if let frontmost = frontmost,
           let bid = frontmost.bundleIdentifier,
           bid != Bundle.main.bundleIdentifier {
            self.previousApp = frontmost
            self.previousAppName = frontmost.localizedName ?? ""
            print("🎯 [TextInjector] 鎖定目標 App: \(self.previousAppName) (PID: \(frontmost.processIdentifier))")
        }
    }

    /// 檢查輔助使用權限
    @discardableResult
    public nonisolated static func checkAccessibilityPermission(prompt: Bool = false) -> Bool {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt]
        return AXIsProcessTrustedWithOptions(options)
    }

    /// 精準注入文字到目標 App 游標處
    public func inject(text: String, completion: (() -> Void)? = nil) {
        guard !text.isEmpty else {
            completion?()
            return
        }

        // 1. 寫入系統剪貼簿
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        // 2. 切換回目標 App 並強制取得焦點
        if let app = previousApp, !app.isTerminated {
            app.activate(options: .activateIgnoringOtherApps)
        } else if let front = NSWorkspace.shared.frontmostApplication,
                  let bid = front.bundleIdentifier,
                  bid != Bundle.main.bundleIdentifier {
            front.activate(options: .activateIgnoringOtherApps)
        }

        // 3. 延遲 160ms 確保 WindowServer 將 Key 視窗焦點完全移交給目標 App
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            // 優先檢查輔助使用權限，若未開啟則直接透過 AppleScript 貼上
            if !AXIsProcessTrusted() {
                self.pasteViaAppleScript()
            } else {
                self.executePasteKeystroke()
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                completion?()
            }
        }
    }

    /// 工業級 CGEvent 按鍵注入（與 Maccy、Raycast 相同標準）
    private func executePasteKeystroke() {
        let vKeyCode: CGKeyCode = 9 // 'v' 鍵

        // 使用 .combinedSessionState 確保 Command 修飾鍵能被目標 App 正確辨識
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false) else {
            // 若無法建立 CGEventSource 則使用 AppleScript 備援
            pasteViaAppleScript()
            return
        }

        // 精準設置 Command 鍵 flag，keyUp 不帶 mask 以確保按鍵完全釋放
        keyDown.flags = .maskCommand
        keyUp.flags = []

        // 全域發送至 HID 事件匯流排與 Session 匯流排，確保各類 App 均能接收
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)

        keyDown.post(tap: .cgSessionEventTap)
        keyUp.post(tap: .cgSessionEventTap)

        print("🚀 [TextInjector] Cmd+V 注入完成 (目標: \(previousAppName), PID: \(previousApp?.processIdentifier ?? 0))")
    }

    /// 備援方案：以 Unix PID 精準鎖定處理程序並執行 AppleScript 貼上
    private func pasteViaAppleScript() {
        let scriptSource: String
        if let pid = previousApp?.processIdentifier {
            scriptSource = """
            tell application "System Events"
                set frontmost of (first process whose unix id is \(pid)) to true
                delay 0.05
                keystroke "v" using command down
            end tell
            """
        } else {
            scriptSource = """
            tell application "System Events"
                keystroke "v" using command down
            end tell
            """
        }

        if let script = NSAppleScript(source: scriptSource) {
            var error: NSDictionary?
            script.executeAndReturnError(&error)
            if let error = error {
                print("⚠️ [TextInjector] AppleScript 貼上失敗: \(error)")
            } else {
                print("✅ [TextInjector] AppleScript 貼上成功")
            }
        }
    }
}
