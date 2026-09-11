import AppKit
import ApplicationServices
import Carbon

@MainActor
public final class TextInjector {
    public static let shared = TextInjector()

    /// 記錄使用者在開啟語音輸入前的前景焦點應用程式
    public var previousApp: NSRunningApplication?
    private var previousAppName: String = ""

    private init() {}

    /// 記錄當前使用者正在使用的應用程式
    public func captureTargetApp() {
        let frontmost = NSWorkspace.shared.frontmostApplication
        if let frontmost = frontmost, frontmost.bundleIdentifier != Bundle.main.bundleIdentifier {
            self.previousApp = frontmost
            self.previousAppName = frontmost.localizedName ?? ""
            print("🎯 鎖定目標 App: \(previousAppName) (PID: \(frontmost.processIdentifier))")
        }
    }

    /// 檢查輔助使用權限
    @discardableResult
    public nonisolated static func checkAccessibilityPermission(prompt: Bool = false) -> Bool {
        let options: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt]
        return AXIsProcessTrustedWithOptions(options)
    }

    /// 精準注入文字到目標 App
    public func inject(text: String, completion: (() -> Void)? = nil) {
        guard !text.isEmpty else { return }

        // 1. 寫入系統剪貼簿
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        // 2. 切換回目標 App
        if let app = previousApp, !app.isTerminated {
            if #available(macOS 14.0, *) {
                app.activate()
            } else {
                app.activate(options: .activateIgnoringOtherApps)
            }
        }

        // 3. 延遲 200ms 確保目標視窗已成為焦點且完全就緒
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            // 使用 AppleScript 主動指定目標 App 並貼上（最可靠的方式）
            self.pasteViaAppleScript(targetAppName: self.previousAppName)
            completion?()
        }
    }

    /// 最可靠方案：透過 AppleScript 指定 App 名稱，並執行 keystroke
    private func pasteViaAppleScript(targetAppName: String) {
        // 先嘗試以目標 App 名稱激活+貼上
        let script1Source: String
        if !targetAppName.isEmpty {
            script1Source = """
            tell application "\(targetAppName)" to activate
            delay 0.1
            tell application "System Events"
                keystroke "v" using command down
            end tell
            """
        } else {
            script1Source = """
            tell application "System Events"
                keystroke "v" using command down
            end tell
            """
        }

        if let script = NSAppleScript(source: script1Source) {
            var error: NSDictionary?
            script.executeAndReturnError(&error)
            if let error = error {
                print("⚠️ AppleScript 貼上失敗: \(error)")
                // 備援：直接用 CGEvent
                pasteViaCGEvent()
            } else {
                print("✅ AppleScript 貼上成功 (target: \(targetAppName))")
            }
        }
    }

    /// 備援方案：CGEvent
    private func pasteViaCGEvent() {
        let source = CGEventSource(stateID: .privateState)
        let vKeyCode: CGKeyCode = 9

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false) else {
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        if let pid = previousApp?.processIdentifier {
            keyDown.postToPid(pid)
            keyUp.postToPid(pid)
        } else {
            keyDown.post(tap: .cghidEventTap)
            keyUp.post(tap: .cghidEventTap)
        }
    }
}
