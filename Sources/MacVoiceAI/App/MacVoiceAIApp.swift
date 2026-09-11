import SwiftUI
import AppKit
import Combine

@main
struct MacVoiceAIApp: App {
    @StateObject private var appState = AppState.shared
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        MenuBarExtra("MacVoiceAI", systemImage: appState.speechEngine.isRecording ? "waveform.circle.fill" : "mic.fill") {
            MenuBarView()
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    private var cancellables = Set<AnyCancellable>()

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        // 設定 HUD 聯動監聽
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

        // 提示權限（若未授權則主動引導）
        _ = TextInjector.checkAccessibilityPermission(prompt: true)
    }
}
