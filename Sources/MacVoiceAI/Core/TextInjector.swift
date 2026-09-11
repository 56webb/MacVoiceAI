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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            // 優先嘗試 AppleScript System Events 發送 Cmd+V（在 macOS 上相容性最高、最不受 TCC 重編譯 Hash 失效影響）
            let scriptSource = """
            tell application "System Events"
                keystroke "v" using command down
            end tell
            """
            var err: NSDictionary?
            let appleScript = NSAppleScript(source: scriptSource)
            appleScript?.executeAndReturnError(&err)
            if let err = err {
                print("⚠️ [TextInjector] AppleScript 提示: \(err)，改由 CGEvent 補充發送")
            } else {
                print("✅ [TextInjector] AppleScript Cmd+V 成功發送至目標視窗")
            }

            // 輔助雙重保險：發送標準 CGEvent Cmd+V
            self.executeCleanCmdV()

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                completion?()
            }
        }
    }

    /// 發送獨立乾淨的 ⌘ + V 按鍵事件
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

        keyDown.post(tap: .cghidEventTap)
        keyDown.post(tap: .cgSessionEventTap)
        usleep(25_000)
        keyUp.post(tap: .cghidEventTap)
        keyUp.post(tap: .cgSessionEventTap)
    }
}
