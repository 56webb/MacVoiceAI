import SwiftUI
import AppKit

@MainActor
public struct HistoryView: View {
    @ObservedObject var appState: AppState = .shared
    @ObservedObject var lexiconManager: LexiconManager = .shared

    @State private var selectedItem: HistoryItem?
    @State private var correctedInput: String = ""
    @State private var showLearnSheet: Bool = false

    public var body: some View {
        VStack(spacing: 0) {
            // 頂部工具列
            HStack {
                Text("辨識歷史與智慧修正學習")
                    .font(.headline)
                Spacer()
                Button("清空歷史") {
                    appState.clearHistory()
                }
                .buttonStyle(.plain)
                .foregroundColor(.red.opacity(0.8))
                .font(.caption)
            }
            .padding()

            Divider()

            if appState.historyItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary.opacity(0.4))
                    Text("尚無辨識記錄")
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(appState.historyItems) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label(item.mode.rawValue, systemImage: item.mode.icon)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.15))
                                    .cornerRadius(4)

                                Spacer()

                                Text(item.timestamp, style: .time)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }

                            Text(item.finalText)
                                .font(.system(size: 14))
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if item.rawText != item.finalText {
                                Text("原始語音：\(item.rawText)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }

                            // 動作列
                            HStack(spacing: 12) {
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(item.finalText, forType: .string)
                                } label: {
                                    Label("複製", systemImage: "doc.on.doc")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)

                                Button {
                                    selectedItem = item
                                    correctedInput = item.finalText
                                    showLearnSheet = true
                                } label: {
                                    Label("記錄修正 (學習)", systemImage: "pencil.and.outline")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                .listStyle(.inset)
            }
        }
        .frame(width: 520, height: 480)
        .sheet(isPresented: $showLearnSheet) {
            if let item = selectedItem {
                VStack(alignment: .leading, spacing: 14) {
                    Text("智慧修正學習")
                        .font(.headline)

                    Text("原本文字：")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(item.finalText)
                        .padding(8)
                        .background(Color.secondary.opacity(0.1))
                        .cornerRadius(6)

                    Text("修正後的正確文字：")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    TextField("輸入正確文字...", text: $correctedInput)
                        .textFieldStyle(.roundedBorder)

                    HStack {
                        Spacer()
                        Button("取消") {
                            showLearnSheet = false
                        }
                        Button("儲存並學習") {
                            lexiconManager.learnCorrection(original: item.finalText, corrected: correctedInput)
                            showLearnSheet = false
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(correctedInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding()
                .frame(width: 400)
            }
        }
    }
}
