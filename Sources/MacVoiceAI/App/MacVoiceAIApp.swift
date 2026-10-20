import SwiftUI
import AppKit
import Combine

@main
struct MacVoiceAIApp: App {
    @StateObject private var appState = AppState.shared
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
        } label: {
            if appState.speechEngine.isRecording {
                Image(systemName: "waveform.circle.fill")
            } else {
                Image(nsImage: StatusBarIcon.iceCream)
                    .renderingMode(.template)
            }
        }
        .menuBarExtraStyle(.menu)
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    private var cancellables = Set<AnyCancellable>()

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        // 設定 HUD 懸浮視窗顯示聯動
        AppState.shared.$showFloatingHUD
            .receive(on: DispatchQueue.main)
            .sink { show in
                if show {
                    FloatingHUDController.shared.showHUD()
                } else {
                    FloatingHUDController.shared.hideHUD()
                }
            }
            .store(in: &cancellables)

        // 啟動時主動檢查輔助使用權限
        _ = TextInjector.checkAccessibilityPermission(prompt: true)
    }
}
