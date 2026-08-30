import AppKit
import ApplicationServices

// 1. 檢查輔助使用權限
let trusted = AXIsProcessTrusted()
print("✅ 輔助使用權限: \(trusted ? "已授權" : "❌ 未授權")")

// 2. 檢查前景應用
if let app = NSWorkspace.shared.frontmostApplication {
    print("📍 前景應用: \(app.localizedName ?? "?") (PID: \(app.processIdentifier), Bundle: \(app.bundleIdentifier ?? "?"))")
}

// 3. 測試剪貼簿寫入
let pasteboard = NSPasteboard.general
pasteboard.clearContents()
let testText = "【MacVoiceAI 貼上測試 \(Date())】"
let writeOK = pasteboard.setString(testText, forType: .string)
print("📋 剪貼簿寫入: \(writeOK ? "成功" : "❌ 失敗")")
print("📋 剪貼簿讀回: \(pasteboard.string(forType: .string) ?? "❌ 空")")

// 4. 測試 CGEvent 建立
let source = CGEventSource(stateID: .privateState)
print("🔧 CGEventSource(privateState): \(source != nil ? "成功" : "❌ 失敗")")

if let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true) {
    print("🔧 CGEvent(keyDown v): 成功建立")
    keyDown.flags = .maskCommand
    print("🔧 flags 設定: \(keyDown.flags.rawValue)")
} else {
    print("🔧 CGEvent(keyDown v): ❌ 建立失敗")
}

// 5. 測試 AppleScript
let script = NSAppleScript(source: """
tell application "System Events"
    keystroke "v" using command down
end tell
""")
if let script = script {
    var error: NSDictionary?
    script.executeAndReturnError(&error)
    if let error = error {
        print("📜 AppleScript: ❌ 執行失敗 - \(error)")
    } else {
        print("📜 AppleScript: 成功執行")
    }
} else {
    print("📜 AppleScript: ❌ 初始化失敗")
}

print("\n完成！如果以上全部成功，請檢查是否有文字被貼在前景視窗中。")
