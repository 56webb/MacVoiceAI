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
            print("🎯 [TextInjector] 鎖定目標 App: \(self.targetAppName) (PID: \(frontmost.processIdentifier))")
        }
    }

    /// 檢查並引導使用者開啟 macOS 輔助使用權限
    @discardableResult
    public nonisolated static func checkAccessibilityPermission(prompt: Bool = false) -> Bool {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt]
        return AXIsProcessTrustedWithOptions(options)
    }

    /// 核心文字注入方法：無條件剪貼簿保障 ➜ 喚醒目標 App ➜ 150ms 游標焦點確認 ➜ 注入
    public func inject(text: String, completion: (() -> Void)? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion?()
            return
        }

        // 1. 第一道不可撼動之防線：第一時間無條件寫入系統剪貼簿
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(trimmed, forType: .string)
        print("📋 [TextInjector] 文字已 100% 寫入剪貼簿: \(trimmed)")

        // 2. 切換回目標 App，強制喚醒游標
        let appToActivate = targetApp ?? NSWorkspace.shared.frontmostApplication
        if let app = appToActivate, !app.isTerminated {
            app.activate(options: .activateIgnoringOtherApps)
        }

        // 3. 延遲 150ms 讓 WindowServer 完成視窗切換與目標文字框游標重新閃爍
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self else {
                completion?()
                return
            }

            // 優先嘗試 AppleScript System Events 發送 Cmd+V（在 macOS 上相容性最高、最不受 TCC 重編譯 Hash 失效影響）
            let scriptSource = """
            tell application "System Events"
                keystroke "v" using command down
            end tell
            """
            var err: NSDictionary?
            let appleScript = NSAppleScript(source: scriptSource)
            appleScript?.executeAndReturnError(&err)

            if err == nil {
                print("✅ [TextInjector] AppleScript Cmd+V 成功發送至目標視窗")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    completion?()
                }
                return
            }

            // 備援方案：若 AppleScript 失敗（如未取得自動化權限），才由 CGEvent 備援發送單次貼上
            print("⚠️ [TextInjector] AppleScript 提示: \(String(describing: err))，改由 CGEvent 備援發送")
            self.executeCleanCmdV()

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                completion?()
            }
        }
    }

    /// 發送獨立乾淨的 ⌘ + V 按鍵事件（單次派發）
    private func executeCleanCmdV() {
        let vKeyCode: CGKeyCode = 0x09 // 'v' 鍵

        guard let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false) else {
            return
        }

        // 明確清除其他修飾鍵，只設置 Command
        keyDown.flags = .maskCommand
        keyUp.flags = []

        // 只發送單一 Event Tap，杜絕重複事件
        keyDown.post(tap: .cghidEventTap)
        usleep(25_000)
        keyUp.post(tap: .cghidEventTap)
    }
}
