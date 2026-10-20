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
        ZStack {
            VStack(spacing: 0) {
                headerBar
                if isAddingFavorite { addFavoriteBar }
                Divider().background(Color.white.opacity(0.15))
                categoryBar
                Divider().background(Color.white.opacity(0.1))
                contentList
                Divider().background(Color.white.opacity(0.15))
                footerBar
            }
            .frame(width: 640, height: 520)
            .background(
                ZStack {
                    ClipboardVisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                    RoundedRectangle(cornerRadius: 16)
                        .fill(Color.black.opacity(0.42))
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(VoicePalette.hairline, lineWidth: 1)
                }
            )
            .cornerRadius(16)
            .shadow(color: Color.black.opacity(0.5), radius: 28, x: 0, y: 14)

            if let preview = clipboardManager.previewEntry {
                ClipboardPreviewOverlay(
                    entry: preview,
                    onPaste: { clipboardManager.pasteEntry(preview) },
                    onClose: { clipboardManager.dismissPreview() }
                )
            }
        }
        .onAppear { setupKeyboardDelegates() }
        .onChange(of: searchText) { _ in clipboardManager.selectedIndex = 0 }
        .onChange(of: selectedTab) { _ in clipboardManager.selectedIndex = 0 }
        .onChange(of: clipboardManager.importExportMessage) { msg in
            guard msg != nil else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if clipboardManager.importExportMessage == msg {
                    clipboardManager.importExportMessage = nil
                }
            }
        }
        .overlay(alignment: .top) {
            if let msg = clipboardManager.importExportMessage {
                Text(msg)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(VoicePalette.charcoal)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(VoicePalette.metal)
                    .cornerRadius(8)
                    .padding(.top, 56)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: clipboardManager.importExportMessage)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(.white.opacity(0.6))
                .font(.system(size: 14))

            TextField("搜尋…", text: $searchText)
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

            Menu {
                Button {
                    _ = clipboardManager.exportFavorites()
                } label: {
                    Label("匯出最愛…", systemImage: "square.and.arrow.up")
                }
                .disabled(clipboardManager.favoriteEntries.isEmpty)

                Button {
                    _ = clipboardManager.importFavorites()
                    selectedTab = 0
                } label: {
                    Label("匯入最愛…", systemImage: "square.and.arrow.down")
                }
            } label: {
                Image(systemName: "square.and.arrow.up.on.square")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.7))
                    .padding(6)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(6)
            }
            .menuStyle(.borderlessButton)
            .help("匯出／匯入最愛 JSON")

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
                .foregroundColor(VoicePalette.silverBright)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.1))
                .cornerRadius(6)
            }
            .buttonStyle(.plain)

            Button {
                clipboardManager.hideClipboardWindow()
            } label: {
                Text("ESC")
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
    }

    private var addFavoriteBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "star.fill")
                .foregroundColor(VoicePalette.silverBright)
                .font(.system(size: 12))

            TextField("常用文字（統編、地址、Prompt…）", text: $newFavoriteText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundColor(.white)
                .onSubmit { submitNewFavorite() }

            Button("儲存") {
                submitNewFavorite()
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(VoicePalette.charcoal)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(VoicePalette.metal)
            .cornerRadius(5)
            .buttonStyle(.plain)
            .disabled(newFavoriteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.06))
        .overlay(Rectangle().frame(height: 1).foregroundColor(VoicePalette.silver.opacity(0.22)), alignment: .bottom)
    }

    private var categoryBar: some View {
        HStack(spacing: 8) {
            categoryButton(title: "最愛", count: clipboardManager.favoriteEntries.count, icon: "star.fill", tag: 0, highlightColor: VoicePalette.silverBright)
            categoryButton(title: "全部", count: filteredEntries(for: 1).count, icon: "square.stack.3d.up.fill", tag: 1, highlightColor: VoicePalette.silver)
            categoryButton(title: "語音", count: filteredEntries(for: 2).count, icon: "mic.fill", tag: 2, highlightColor: VoicePalette.silver)
            categoryButton(title: "複製", count: filteredEntries(for: 3).count, icon: "doc.on.clipboard.fill", tag: 3, highlightColor: VoicePalette.silver)

            Spacer()

            if selectedTab == 0 && searchText.isEmpty && !clipboardManager.favoriteEntries.isEmpty {
                Text("拖曳可排序")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.35))
            }

            Button {
                clipboardManager.clearAllNonFavorites()
            } label: {
                Label("清空歷史", systemImage: "trash")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.45))
            }
            .buttonStyle(.plain)
            .help("清空非最愛的歷史（保留最愛）")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - List

    @ViewBuilder
    private var contentList: some View {
        let entries = filteredEntries(for: selectedTab)

        if entries.isEmpty {
            emptyState
        } else if selectedTab == 0 && searchText.isEmpty {
            // 最愛：可拖曳排序
            List {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    ClipboardEntryRow(
                        entry: entry,
                        index: index,
                        showHotkeyBadge: index < 9,
                        isFavorite: true,
                        isSelected: clipboardManager.selectedIndex == index,
                        onSelect: {
                            clipboardManager.selectedIndex = index
                            clipboardManager.pasteEntry(entry)
                        },
                        onPreview: {
                            clipboardManager.selectedIndex = index
                            clipboardManager.showPreview(entry)
                        },
                        onToggleFavorite: {
                            clipboardManager.toggleFavorite(for: entry)
                        },
                        onDelete: {
                            clipboardManager.deleteEntry(id: entry.id)
                        }
                    )
                    .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                .onMove { source, dest in
                    clipboardManager.moveFavorites(from: source, to: dest)
                    // 拖曳後維持合理選取
                    clipboardManager.selectedIndex = min(clipboardManager.selectedIndex, max(entries.count - 1, 0))
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 1)
        } else {
            ScrollViewReader { scrollProxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            ClipboardEntryRow(
                                entry: entry,
                                index: index,
                                showHotkeyBadge: index < 9,
                                isFavorite: clipboardManager.favoriteEntries.contains(where: { $0.id == entry.id || $0.content == entry.content }),
                                isSelected: clipboardManager.selectedIndex == index,
                                onSelect: {
                                    clipboardManager.selectedIndex = index
                                    clipboardManager.pasteEntry(entry)
                                },
                                onPreview: {
                                    clipboardManager.selectedIndex = index
                                    clipboardManager.showPreview(entry)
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
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: emptyStateIcon)
                .font(.system(size: 34, weight: .light))
                .foregroundColor(.white.opacity(0.28))
            Text(emptyStateTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white.opacity(0.7))
            Text(emptyStateSubtitle)
                .font(.system(size: 11.5))
                .foregroundColor(.white.opacity(0.42))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            if selectedTab == 0 && searchText.isEmpty {
                HStack(spacing: 10) {
                    Button {
                        withAnimation { isAddingFavorite = true }
                    } label: {
                        Label("新增最愛", systemImage: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(VoicePalette.charcoal)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(VoicePalette.metal)
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)

                    Button {
                        _ = clipboardManager.importFavorites()
                    } label: {
                        Label("匯入最愛", systemImage: "square.and.arrow.down")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.12))
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            hintChip("1–9", "貼上")
            hintChip("↑↓", "選擇")
            hintChip("Space", "預覽")
            hintChip("↵", "貼上")
            hintChip("ESC", "關閉")
            Spacer()
            Text(HotKeyManager.shared.clipboardHotkeyDescription)
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundColor(VoicePalette.silverBright)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.1))
                .cornerRadius(5)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.28))
    }

    // MARK: - Helpers

    private func setupKeyboardDelegates() {
        clipboardManager.onRequestMoveDown = {
            let total = filteredEntries(for: selectedTab).count
            guard total > 0 else { return }
            withAnimation(.easeInOut(duration: 0.1)) {
                clipboardManager.selectedIndex = min(clipboardManager.selectedIndex + 1, total - 1)
            }
        }
        clipboardManager.onRequestMoveUp = {
            withAnimation(.easeInOut(duration: 0.1)) {
                clipboardManager.selectedIndex = max(clipboardManager.selectedIndex - 1, 0)
            }
        }
        clipboardManager.onPasteCurrentSelection = {
            let list = filteredEntries(for: selectedTab)
            guard !list.isEmpty else { return }
            let index = min(max(clipboardManager.selectedIndex, 0), list.count - 1)
            clipboardManager.pasteEntry(list[index])
        }
        clipboardManager.onPasteByNumber = { number in
            let list = filteredEntries(for: selectedTab)
            let index = number - 1
            guard index >= 0, index < list.count else { return }
            clipboardManager.pasteEntry(list[index])
        }
        clipboardManager.onRequestPreviewSelection = {
            let list = filteredEntries(for: selectedTab)
            guard !list.isEmpty else { return }
            let index = min(max(clipboardManager.selectedIndex, 0), list.count - 1)
            clipboardManager.showPreview(list[index])
        }
    }

    private var emptyStateIcon: String {
        if !searchText.isEmpty { return "magnifyingglass" }
        switch selectedTab {
        case 0: return "star"
        case 2: return "mic"
        case 3: return "doc.on.clipboard"
        default: return "tray"
        }
    }

    private var emptyStateTitle: String {
        if !searchText.isEmpty { return "找不到符合的內容" }
        switch selectedTab {
        case 0: return "還沒有最愛"
        case 2: return "尚無語音紀錄"
        case 3: return "尚無複製紀錄"
        default: return "剪貼簿是空的"
        }
    }

    private var emptyStateSubtitle: String {
        if !searchText.isEmpty { return "換個關鍵字試試" }
        switch selectedTab {
        case 0: return "新增或匯入最愛；排在前 9 名可用 1–9 鍵貼上"
        case 2: return "語音輸入後會出現在這裡"
        case 3: return "在其他 App 複製文字後會出現在此"
        default: return "開始語音或複製文字後，歷史會顯示在此"
        }
    }

    private func hintChip(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.85))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.white.opacity(0.12))
                .cornerRadius(4)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(.white.opacity(0.5))
        }
    }

    private func submitNewFavorite() {
        let trimmed = newFavoriteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        clipboardManager.addCustomFavorite(trimmed)
        newFavoriteText = ""
        isAddingFavorite = false
        selectedTab = 0
        clipboardManager.selectedIndex = 0
    }

    private func categoryButton(title: String, count: Int, icon: String, tag: Int, highlightColor: Color) -> some View {
        Button {
            selectedTab = tag
            clipboardManager.selectedIndex = 0
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: selectedTab == tag ? .bold : .medium))
                Text("\(count)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundColor(selectedTab == tag ? highlightColor.opacity(0.95) : .white.opacity(0.35))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.white.opacity(selectedTab == tag ? 0.12 : 0.06))
                    .cornerRadius(4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(selectedTab == tag ? highlightColor.opacity(0.22) : Color.white.opacity(0.06))
            .foregroundColor(selectedTab == tag ? highlightColor : .white.opacity(0.78))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selectedTab == tag ? highlightColor.opacity(0.55) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func filteredEntries(for tab: Int) -> [ClipboardEntry] {
        let base: [ClipboardEntry]
        switch tab {
        case 0: base = clipboardManager.favoriteEntries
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

// MARK: - Row

@MainActor
struct ClipboardEntryRow: View {
    let entry: ClipboardEntry
    let index: Int
    let showHotkeyBadge: Bool
    let isFavorite: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let onPreview: () -> Void
    let onToggleFavorite: () -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false

    private var sourceColor: Color {
        switch entry.sourceType {
        case .customFavorite: return VoicePalette.silverBright
        case .voice: return VoicePalette.silver
        case .manual: return VoicePalette.silverDim
        }
    }

    private var rowBackground: Color {
        if isSelected { return Color.white.opacity(0.16) }
        if isHovered { return Color.white.opacity(0.1) }
        return Color.white.opacity(0.05)
    }

    private var strokeColor: Color {
        if isSelected { return VoicePalette.silverBright.opacity(0.7) }
        if isFavorite { return VoicePalette.silver.opacity(0.35) }
        if isHovered { return VoicePalette.silver.opacity(0.28) }
        return Color.white.opacity(0.06)
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(alignment: .top, spacing: 10) {
                if showHotkeyBadge {
                    Text("\(index + 1)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundColor(isSelected ? VoicePalette.charcoal : .white.opacity(0.75))
                        .frame(width: 22, height: 22)
                        .background(isSelected ? VoicePalette.silverBright : Color.white.opacity(0.12))
                        .cornerRadius(6)
                } else if isSelected {
                    Image(systemName: "arrowtriangle.right.fill")
                        .font(.system(size: 8))
                        .foregroundColor(VoicePalette.silverBright)
                        .frame(width: 22)
                        .padding(.top, 5)
                } else {
                    Color.clear.frame(width: 22)
                }

                Image(systemName: entry.sourceType.icon)
                    .font(.system(size: 11))
                    .foregroundColor(sourceColor)
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(5)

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

                // 預覽完整內容
                Button(action: onPreview) {
                    Image(systemName: "eye")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.55))
                        .padding(4)
                }
                .buttonStyle(.plain)
                .help("預覽完整內容（Space）")

                Button(action: onToggleFavorite) {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(isFavorite ? VoicePalette.silverBright : .white.opacity(0.3))
                        .padding(4)
                }
                .buttonStyle(.plain)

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

// MARK: - 完整內容預覽

@MainActor
private struct ClipboardPreviewOverlay: View {
    let entry: ClipboardEntry
    let onPaste: () -> Void
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture { onClose() }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("完整內容", systemImage: "doc.text.magnifyingglass")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                    Spacer()
                    Text("\(entry.characterCount) 字")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.45))
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white.opacity(0.7))
                            .padding(6)
                            .background(Color.white.opacity(0.12))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }

                ScrollView {
                    Text(entry.content)
                        .font(.system(size: 14, weight: .regular, design: .rounded))
                        .foregroundColor(.white.opacity(0.95))
                        .lineSpacing(5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 320)

                HStack {
                    Text("ESC 關閉 · ↵ 貼上")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.4))
                    Spacer()
                    Button("關閉", action: onClose)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.8))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(7)
                        .buttonStyle(.plain)

                    Button(action: onPaste) {
                        Label("貼上", systemImage: "arrow.down.doc.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(VoicePalette.charcoal)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(VoicePalette.metal)
                            .cornerRadius(7)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .frame(width: 520)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color(white: 0.12).opacity(0.98))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Color.white.opacity(0.2), lineWidth: 1)
                    )
            )
            .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
        }
        .frame(width: 640, height: 520)
        .transition(.opacity)
    }
}

private struct ClipboardVisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
