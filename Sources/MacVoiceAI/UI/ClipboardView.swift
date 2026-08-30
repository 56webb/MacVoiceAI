import SwiftUI

public struct ClipboardView: View {
    @ObservedObject var clipboardManager: ClipboardManager = .shared
    @State private var selectedTab: Int = 0 // 0: 全部, 1: 語音, 2: 手動
    @State private var searchText: String = ""

    public var body: some View {
        VStack(spacing: 0) {
            // 頂部搜尋列與關閉提示
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.white.opacity(0.6))
                    .font(.system(size: 14))

                TextField("搜尋剪貼簿與語音紀錄...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white)

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Text("ESC 關閉")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.4))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(4)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.black.opacity(0.25))

            Divider().background(Color.white.opacity(0.15))

            // 類別切換 Segments
            HStack(spacing: 8) {
                categoryButton(title: "全部 (\(filteredEntries(for: 0).count))", icon: "square.stack.3d.up.fill", tag: 0)
                categoryButton(title: "語音輸入 (\(filteredEntries(for: 1).count)/20)", icon: "mic.fill", tag: 1)
                categoryButton(title: "手動複製 (\(filteredEntries(for: 2).count)/20)", icon: "doc.on.clipboard.fill", tag: 2)

                Spacer()

                Button {
                    clipboardManager.clearAll()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("清空所有剪貼簿紀錄")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider().background(Color.white.opacity(0.1))

            // 列表區域
            let entries = filteredEntries(for: selectedTab)
            if entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 36))
                        .foregroundColor(.white.opacity(0.3))
                    Text(searchText.isEmpty ? "尚無紀錄" : "找不到符合的內容")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(entries) { entry in
                            ClipboardEntryRow(entry: entry) {
                                clipboardManager.pasteEntry(entry)
                            } onDelete: {
                                clipboardManager.deleteEntry(id: entry.id)
                            }
                        }
                    }
                    .padding(10)
                }
            }

            Divider().background(Color.white.opacity(0.15))

            // 底部提示
            HStack {
                Text("💡 點擊任一項目即可直接填入游標處")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                Text("快捷鍵: \(HotKeyManager.shared.clipboardHotkeyDescription)")
                    .font(.system(size: 11))
                    .foregroundColor(.cyan.opacity(0.8))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.2))
        }
        .frame(width: 480, height: 420)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.white.opacity(0.25), lineWidth: 1)
            }
        )
        .cornerRadius(16)
        .shadow(color: Color.black.opacity(0.45), radius: 25, x: 0, y: 12)
    }

    private func categoryButton(title: String, icon: String, tag: Int) -> some View {
        Button {
            selectedTab = tag
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 11, weight: selectedTab == tag ? .bold : .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(selectedTab == tag ? Color.cyan.opacity(0.3) : Color.white.opacity(0.08))
            .foregroundColor(selectedTab == tag ? .cyan : .white.opacity(0.8))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selectedTab == tag ? Color.cyan.opacity(0.6) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func filteredEntries(for tab: Int) -> [ClipboardEntry] {
        var base: [ClipboardEntry] = []
        switch tab {
        case 0: base = clipboardManager.allEntries
        case 1: base = clipboardManager.voiceEntries
        case 2: base = clipboardManager.manualEntries
        default: base = clipboardManager.allEntries
        }

        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return base
        }

        return base.filter { $0.content.localizedCaseInsensitiveContains(searchText) }
    }
}

/// 每一列紀錄視圖
struct ClipboardEntryRow: View {
    let entry: ClipboardEntry
    let onSelect: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 10) {
                // 來源標籤圖示
                Image(systemName: entry.sourceType.icon)
                    .font(.system(size: 12))
                    .foregroundColor(entry.sourceType == .voice ? .cyan : .green)
                    .frame(width: 20, height: 20)
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(5)

                // 文字內容
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.content)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 8) {
                        Text(entry.sourceType.rawValue)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(entry.sourceType == .voice ? .cyan : .green)

                        Text("•")
                            .font(.system(size: 8))
                            .foregroundColor(.white.opacity(0.3))

                        Text("\(entry.characterCount) 字")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.4))

                        Spacer()

                        Text(entry.timestamp, style: .time)
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.4))
                    }
                }

                if isHovered {
                    Button(action: onDelete) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white.opacity(0.6))
                            .padding(4)
                            .background(Color.white.opacity(0.15))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(isHovered ? Color.white.opacity(0.15) : Color.white.opacity(0.06))
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isHovered ? Color.cyan.opacity(0.4) : Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
