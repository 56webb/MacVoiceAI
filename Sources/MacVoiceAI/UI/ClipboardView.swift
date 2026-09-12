import SwiftUI
import AppKit

@MainActor
public struct ClipboardView: View {
    @ObservedObject var clipboardManager: ClipboardManager = .shared
    @State private var selectedTab: Int = 0 // 0: 最愛, 1: 全部, 2: 語音, 3: 手動複製
    @State private var searchText: String = ""
    @State private var newFavoriteText: String = ""
    @State private var isAddingFavorite: Bool = false

    public var body: some View {
        VStack(spacing: 0) {
            // 頂部搜尋列與手動新增最愛按鈕
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.white.opacity(0.6))
                    .font(.system(size: 14))

                TextField("搜尋剪貼簿、最愛與語音紀錄...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white)

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        clipboardManager.selectedIndex = 0
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                        isAddingFavorite.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isAddingFavorite ? "chevron.up" : "plus")
                            .font(.system(size: 10, weight: .bold))
                        Text("新增最愛")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(.yellow)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.yellow.opacity(0.18))
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)

                Button {
                    clipboardManager.hideClipboardWindow()
                } label: {
                    Text("ESC 關閉")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.5))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(5)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Color.black.opacity(0.35))

            // 手動新增最愛展開列
            if isAddingFavorite {
                HStack(spacing: 8) {
                    Image(systemName: "star.fill")
                        .foregroundColor(.yellow)
                        .font(.system(size: 12))

                    TextField("輸入常用文字（如常用 Prompt、公司統編、地址等）...", text: $newFavoriteText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundColor(.white)
                        .onSubmit {
                            submitNewFavorite()
                        }

                    Button("儲存至最愛") {
                        submitNewFavorite()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.yellow)
                    .cornerRadius(5)
                    .buttonStyle(.plain)
                    .disabled(newFavoriteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.yellow.opacity(0.12))
                .overlay(Rectangle().frame(height: 1).foregroundColor(Color.yellow.opacity(0.3)), alignment: .bottom)
            }

            Divider().background(Color.white.opacity(0.15))

            // 分類切換 Segments（最愛群組無上限排首位）
            HStack(spacing: 6) {
                categoryButton(title: "⭐ 最愛 (\(clipboardManager.favoriteEntries.count))", icon: "star.fill", tag: 0, highlightColor: .yellow)
                categoryButton(title: "全部 (\(filteredEntries(for: 1).count))", icon: "square.stack.3d.up.fill", tag: 1, highlightColor: .cyan)
                categoryButton(title: "語音 (\(filteredEntries(for: 2).count)/20)", icon: "mic.fill", tag: 2, highlightColor: .cyan)
                categoryButton(title: "複製 (\(filteredEntries(for: 3).count)/20)", icon: "doc.on.clipboard.fill", tag: 3, highlightColor: .cyan)

                Spacer()

                Button {
                    clipboardManager.clearAllNonFavorites()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
                .help("清空非最愛的歷史紀錄（保留最愛）")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)

            Divider().background(Color.white.opacity(0.1))

            // 列表內容區域（支援鍵盤上下方向鍵導航與自動捲動）
            let entries = filteredEntries(for: selectedTab)
            if entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: selectedTab == 0 ? "star" : "doc.on.clipboard")
                        .font(.system(size: 36))
                        .foregroundColor(.white.opacity(0.25))
                    Text(selectedTab == 0 ? "尚無最愛項目，點擊右側 ⭐ 或上方「新增最愛」即可加入常用！" : (searchText.isEmpty ? "尚無紀錄" : "找不到符合的內容"))
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.5))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                ClipboardEntryRow(
                                    entry: entry,
                                    isFavorite: clipboardManager.favoriteEntries.contains(where: { $0.id == entry.id || $0.content == entry.content }),
                                    isSelected: clipboardManager.selectedIndex == index,
                                    onSelect: {
                                        clipboardManager.selectedIndex = index
                                        clipboardManager.pasteEntry(entry)
                                    },
                                    onToggleFavorite: {
                                        clipboardManager.toggleFavorite(for: entry)
                                    },
                                    onDelete: {
                                        clipboardManager.deleteEntry(id: entry.id)
                                    }
                                )
                                .id(entry.id)
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: clipboardManager.selectedIndex) { newIndex in
                        if newIndex >= 0 && newIndex < entries.count {
                            withAnimation(.easeInOut(duration: 0.12)) {
                                scrollProxy.scrollTo(entries[newIndex].id, anchor: .center)
                            }
                        }
                    }
                }
            }

            Divider().background(Color.white.opacity(0.15))

            // 底部狀態列（清楚標示鍵盤操作指引）
            HStack {
                Text("↑ ↓ 移動選擇 ｜ ↵ 貼入游標 ｜ ESC 關閉 ｜ ⭐ 常用最愛")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.6))
                Spacer()
                Text("快捷鍵: \(HotKeyManager.shared.clipboardHotkeyDescription)")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.cyan.opacity(0.95))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.28))
        }
        .frame(width: 530, height: 470)
        .background(
            ZStack {
                ClipboardVisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.white.opacity(0.22), lineWidth: 1)
            }
        )
        .cornerRadius(16)
        .shadow(color: Color.black.opacity(0.5), radius: 28, x: 0, y: 14)
        .onAppear {
            setupKeyboardDelegates()
        }
        .onChange(of: searchText) { _ in
            clipboardManager.selectedIndex = 0
        }
        .onChange(of: selectedTab) { _ in
            clipboardManager.selectedIndex = 0
        }
    }

    private func setupKeyboardDelegates() {
        clipboardManager.onRequestMoveDown = {
            let total = filteredEntries(for: selectedTab).count
            if total > 0 {
                withAnimation(.easeInOut(duration: 0.1)) {
                    clipboardManager.selectedIndex = min(clipboardManager.selectedIndex + 1, total - 1)
                }
            }
        }
        clipboardManager.onRequestMoveUp = {
            withAnimation(.easeInOut(duration: 0.1)) {
                clipboardManager.selectedIndex = max(clipboardManager.selectedIndex - 1, 0)
            }
        }
        clipboardManager.onPasteCurrentSelection = {
            let list = filteredEntries(for: selectedTab)
            if !list.isEmpty {
                let index = min(max(clipboardManager.selectedIndex, 0), list.count - 1)
                clipboardManager.pasteEntry(list[index])
            }
        }
    }

    private func submitNewFavorite() {
        let trimmed = newFavoriteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        clipboardManager.addCustomFavorite(trimmed)
        newFavoriteText = ""
        isAddingFavorite = false
        selectedTab = 0 // 切換到最愛分頁
        clipboardManager.selectedIndex = 0
    }

    private func categoryButton(title: String, icon: String, tag: Int, highlightColor: Color) -> some View {
        Button {
            selectedTab = tag
            clipboardManager.selectedIndex = 0
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10))
                Text(title)
                    .font(.system(size: 11, weight: selectedTab == tag ? .bold : .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(selectedTab == tag ? highlightColor.opacity(0.25) : Color.white.opacity(0.08))
            .foregroundColor(selectedTab == tag ? highlightColor : .white.opacity(0.8))
            .cornerRadius(7)
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(selectedTab == tag ? highlightColor.opacity(0.6) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func filteredEntries(for tab: Int) -> [ClipboardEntry] {
        var base: [ClipboardEntry] = []
        switch tab {
        case 0: base = clipboardManager.favoriteEntries // ⭐ 最愛（數量無限）
        case 1: base = clipboardManager.allEntries
        case 2: base = clipboardManager.voiceEntries
        case 3: base = clipboardManager.manualEntries
        default: base = clipboardManager.allEntries
        }

        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return base
        }

        return base.filter { $0.content.localizedCaseInsensitiveContains(searchText) }
    }
}

/// 每一列紀錄視圖（支援鍵盤選取高亮、⭐ 收藏與一鍵貼上注入）
@MainActor
struct ClipboardEntryRow: View {
    let entry: ClipboardEntry
    let isFavorite: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let onToggleFavorite: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false

    private var sourceColor: Color {
        switch entry.sourceType {
        case .customFavorite: return .yellow
        case .voice: return .cyan
        case .manual: return .green
        }
    }

    private var rowBackground: Color {
        if isSelected {
            return Color.cyan.opacity(0.24)
        } else if isHovered {
            return Color.white.opacity(0.12)
        } else {
            return Color.white.opacity(0.06)
        }
    }

    private var strokeColor: Color {
        if isSelected {
            return Color.cyan.opacity(0.9)
        } else if isFavorite {
            return Color.yellow.opacity(0.35)
        } else if isHovered {
            return Color.cyan.opacity(0.35)
        } else {
            return Color.white.opacity(0.06)
        }
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 10) {
                // 選中指示指標
                if isSelected {
                    Image(systemName: "arrowtriangle.right.fill")
                        .font(.system(size: 8))
                        .foregroundColor(.cyan)
                        .padding(.top, 5)
                }

                // 來源標籤圖示
                Image(systemName: entry.sourceType.icon)
                    .font(.system(size: 11))
                    .foregroundColor(sourceColor)
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(5)

                // 文字內容
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.content)
                        .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                        .foregroundColor(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 6) {
                        Text(entry.sourceType.rawValue)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(sourceColor)

                        Text("•")
                            .font(.system(size: 7))
                            .foregroundColor(.white.opacity(0.3))

                        Text("\(entry.characterCount) 字")
                            .font(.system(size: 9.5))
                            .foregroundColor(.white.opacity(0.4))

                        Spacer()

                        Text(entry.timestamp, style: .time)
                            .font(.system(size: 9.5))
                            .foregroundColor(.white.opacity(0.4))
                    }
                }

                // 最愛星星按鈕
                Button(action: onToggleFavorite) {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(isFavorite ? .yellow : .white.opacity(0.3))
                        .padding(4)
                }
                .buttonStyle(.plain)
                .help(isFavorite ? "從最愛移除" : "加入最愛（永久保存）")

                // 刪除按鈕
                if isHovered || isSelected {
                    Button(action: onDelete) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white.opacity(0.6))
                            .padding(4)
                            .background(Color.white.opacity(0.15))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(9)
            .background(rowBackground)
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(strokeColor, lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// 毛玻璃效果封裝
private struct ClipboardVisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
