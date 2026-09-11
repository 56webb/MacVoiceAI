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

        // 2. 切換回目標 App 並強制取得焦點（雙重保險：AppKit + AppleScript PID）
        let targetApp = previousApp ?? NSWorkspace.shared.frontmostApplication
        if let app = targetApp, !app.isTerminated {
            app.activate(options: .activateIgnoringOtherApps)
            let pid = app.processIdentifier
            DispatchQueue.global(qos: .userInteractive).async {
                let actScript = "tell application \"System Events\" to set frontmost of (first process whose unix id is \(pid)) to true"
                var err: NSDictionary?
                NSAppleScript(source: actScript)?.executeAndReturnError(&err)
            }
        }

        // 3. 延遲 180ms 確保目標 App 焦點完全就緒
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            if Self.checkAccessibilityPermission(prompt: false) {
                self.executePasteKeystroke()
            } else {
                // 若尚未授權輔助使用，使用 AppleScript 作為備援方案並觸發授權提醒
                self.pasteViaAppleScript()
                _ = Self.checkAccessibilityPermission(prompt: true)
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                completion?()
            }
        }
    }

    /// 工業級 CGEvent 按鍵注入（與 Maccy、Raycast 相同標準）
    private func executePasteKeystroke() {
        let vKeyCode: CGKeyCode = 9 // 'v' 鍵

        guard let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false) else {
            return
        }

        // 精準設置 Command 鍵 flag
        keyDown.flags = .maskCommand
        keyUp.flags = []

        // 1. 發送按下事件
        keyDown.post(tap: .cghidEventTap)
        keyDown.post(tap: .cgSessionEventTap)

        // 2. 加入 25ms 物理按鍵時長
        usleep(25_000)

        // 3. 發送釋放事件
        keyUp.post(tap: .cghidEventTap)
        keyUp.post(tap: .cgSessionEventTap)

        print("🚀 [TextInjector] CGEvent Cmd+V 注入完成")
    }

    /// 備援方案：以 Unix PID 精準鎖定處理程序並執行 AppleScript 貼上
    private func pasteViaAppleScript() {
        let scriptSource: String
        if let pid = previousApp?.processIdentifier {
            scriptSource = """
            tell application "System Events"
                set frontmost of (first process whose unix id is \(pid)) to true
                delay 0.03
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

        DispatchQueue.global(qos: .userInteractive).async {
            if let script = NSAppleScript(source: scriptSource) {
                var error: NSDictionary?
                script.executeAndReturnError(&error)
                if let error = error {
                    print("⚠️ [TextInjector] AppleScript 貼上提示: \(error)")
                } else {
                    print("✅ [TextInjector] AppleScript Cmd+V 貼上成功")
                }
            }
        }
    }
}
