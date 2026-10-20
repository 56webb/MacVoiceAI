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

    /// 核心文字注入：剪貼簿寫入 ➜ 等待修飾鍵釋放 ➜ 喚醒目標 ➜ 單一路徑貼上（避免重複／漏貼）
    public func inject(text: String, completion: (() -> Void)? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion?()
            return
        }

        // 1. 無條件寫入系統剪貼簿
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(trimmed, forType: .string)
        print("📋 [TextInjector] 文字已寫入剪貼簿: \(trimmed)")

        Task { @MainActor in
            // 2. 等待 ⌥/⌘/⇧/⌃ 放開，避免 Option+Space 結束時變成 ⌥⌘V 而貼不上
            await self.waitUntilModifiersReleased()

            // 3. 切換回目標 App
            let appToActivate = self.targetApp ?? NSWorkspace.shared.frontmostApplication
            if let app = appToActivate, !app.isTerminated {
                if #available(macOS 14.0, *) {
                    app.activate()
                } else {
                    app.activate(options: .activateIgnoringOtherApps)
                }
            }

            // 4. 給 WindowServer 足夠時間恢復游標焦點
            try? await Task.sleep(nanoseconds: 220_000_000)

            // 5. 單一路徑貼上：有輔助使用權限優先走 CGEvent；否則走帶 PID 的 AppleScript
            var pasted = false
            if Self.checkAccessibilityPermission(prompt: false) {
                pasted = self.executeCleanCmdV()
                if pasted {
                    print("✅ [TextInjector] CGEvent Cmd+V 已發送（目標: \(self.targetAppName)）")
                } else {
                    print("⚠️ [TextInjector] CGEvent 建立失敗，改走 AppleScript")
                    pasted = self.pasteViaAppleScript(pid: appToActivate?.processIdentifier)
                }
            } else {
                print("⚠️ [TextInjector] 未取得輔助使用權限，改走 AppleScript")
                pasted = self.pasteViaAppleScript(pid: appToActivate?.processIdentifier)
            }

            if !pasted {
                print("❌ [TextInjector] 自動貼上失敗；文字已在剪貼簿，可手動 ⌘V")
            }

            try? await Task.sleep(nanoseconds: 50_000_000)
            completion?()
        }
    }

    /// 等到實體修飾鍵都放開（最多約 1 秒），避免快捷鍵殘留污染 Cmd+V
    private func waitUntilModifiersReleased() async {
        let mask: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
        for _ in 0..<20 {
            let flags = CGEventSource.flagsState(.hidSystemState)
            if flags.intersection(mask).isEmpty {
                return
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        print("⚠️ [TextInjector] 修飾鍵仍未完全釋放，繼續嘗試貼上")
    }

    /// 發送單次乾淨的 ⌘V（使用 privateState，不合併目前鍵盤修飾鍵狀態）
    @discardableResult
    private func executeCleanCmdV() -> Bool {
        let vKeyCode: CGKeyCode = 0x09 // 'v'

        // privateState：不與實體 ⌥/⌘ 狀態合併，避免 Option+Space 殘留導致變成 ⌥⌘V
        guard let source = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false) else {
            return false
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        usleep(25_000)
        keyUp.post(tap: .cghidEventTap)
        return true
    }

    /// 以 Unix PID 鎖定目標行程後再 Cmd+V（不依賴「碰巧」的前台焦點）
    @discardableResult
    private func pasteViaAppleScript(pid: pid_t?) -> Bool {
        let scriptSource: String
        if let pid {
            scriptSource = """
            tell application "System Events"
                set frontmost of (first process whose unix id is \(pid)) to true
                delay 0.08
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

        guard let appleScript = NSAppleScript(source: scriptSource) else {
            return false
        }

        var err: NSDictionary?
        appleScript.executeAndReturnError(&err)
        if let err {
            print("⚠️ [TextInjector] AppleScript 失敗: \(err)")
            return false
        }

        print("✅ [TextInjector] AppleScript Cmd+V 成功（PID: \(pid.map(String.init) ?? "unknown")）")
        return true
    }
}
