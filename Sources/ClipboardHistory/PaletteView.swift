import AppKit
import Quartz
import SwiftUI
import ClipCore

struct PaletteView: View {
    @ObservedObject var model: PaletteModel
    let controller: PaletteController
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                listColumn
                    .frame(minWidth: 280, idealWidth: 330, maxWidth: 380)
                Divider()
                PreviewPane(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer
        }
        .frame(minWidth: 640, minHeight: 380)
        .background(VisualEffectBackground().ignoresSafeArea())
        .overlay { overlayList }
        .overlay(alignment: .bottom) { toastView }
        .onAppear { searchFocused = true }
        .onChange(of: model.focusToken) { searchFocused = true }
    }

    // MARK: 上の検索欄

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("クリップボード履歴を検索", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 18))
                .focused($searchFocused)
            if model.filter != .all {
                Button {
                    model.filter = .all
                } label: {
                    HStack(spacing: 4) {
                        Text(model.filter.label)
                        Image(systemName: "xmark.circle.fill")
                    }
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                }
                .buttonStyle(.plain)
                .help("絞り込みを外す")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    // MARK: 左の一覧

    private var listColumn: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if model.items.isEmpty {
                        Text(model.emptyMessage)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 40)
                            .padding(.horizontal, 16)
                    }
                    let pins = model.pinnedItems
                    if !pins.isEmpty {
                        sectionHeader("ピン留め")
                        ForEach(Array(pins.enumerated()), id: \.element.id) { index, entry in
                            row(entry, pinIndex: index)
                        }
                    }
                    let others = model.unpinnedItems
                    if !others.isEmpty {
                        sectionHeader("履歴")
                        ForEach(others) { entry in
                            row(entry, pinIndex: nil)
                        }
                    }
                }
                .padding(6)
            }
            .onChange(of: model.selectedID) {
                if let id = model.selectedID {
                    proxy.scrollTo(id)
                }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 2)
    }

    private func row(_ entry: ClipEntry, pinIndex: Int?) -> some View {
        EntryRow(entry: entry, pinIndex: pinIndex, isSelected: entry.id == model.selectedID, store: model.store)
            .id(entry.id)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                model.selectedID = entry.id
                controller.perform(model.primaryAction, entry: entry)
            }
            .onTapGesture {
                model.selectedID = entry.id
            }
            .onDrag {
                controller.dragProvider(for: entry)
            }
    }

    // MARK: 下の操作ガイド

    private var footer: some View {
        HStack(spacing: 14) {
            hint(model.shortcutLabel(for: model.primaryAction), model.title(for: model.primaryAction))
            hint(model.shortcutLabel(for: model.secondaryAction), model.title(for: model.secondaryAction))
            hint("⌘K", "操作")
            hint("⌘P", "種類")
            Spacer()
            if !Paster.isTrusted {
                Button("貼り付けを許可…") {
                    Paster.requestTrust()
                    Paster.openAccessibilitySettings()
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.caption.monospaced())
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: 重ねて出す一覧（⌘K / ⌘P）

    @ViewBuilder
    private var overlayList: some View {
        if model.mode == .actions || model.mode == .filters {
            ZStack {
                Color.black.opacity(0.15)
                    .onTapGesture { model.closeOverlay() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.mode == .actions ? "操作" : "種類で絞り込む")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                    if model.mode == .actions {
                        ForEach(Array(model.availableActions.enumerated()), id: \.offset) { index, action in
                            overlayRow(
                                title: model.title(for: action),
                                shortcut: model.shortcutLabel(for: action),
                                index: index
                            )
                        }
                    } else {
                        ForEach(Array(ClipFilter.allCases.enumerated()), id: \.offset) { index, filter in
                            overlayRow(
                                title: filter.label,
                                shortcut: filter == model.filter ? "✓" : "",
                                index: index
                            )
                        }
                    }
                }
                .padding(10)
                .frame(width: 340)
                .background(RoundedRectangle(cornerRadius: 10).fill(.regularMaterial))
                .shadow(radius: 12)
            }
        }
    }

    private func overlayRow(title: String, shortcut: String, index: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(shortcut)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(index == model.overlayIndex ? Color.accentColor.opacity(0.25) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            model.overlayIndex = index
            controller.chooseOverlayItem(index)
        }
    }

    @ViewBuilder
    private var toastView: some View {
        if let toast = model.toast {
            Text(toast)
                .font(.callout)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(.thickMaterial))
                .padding(.bottom, 44)
                .transition(.opacity)
        }
    }
}

// MARK: - 一覧の1行

struct EntryRow: View {
    let entry: ClipEntry
    let pinIndex: Int?
    let isSelected: Bool
    let store: HistoryStore

    var body: some View {
        HStack(spacing: 9) {
            EntryIcon(entry: entry, store: store)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title.isEmpty ? " " : entry.title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let pinIndex, pinIndex < 10 {
                Text("⌘\(pinIndex == 9 ? 0 : pinIndex + 1)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            if entry.isPinned {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.accentColor.opacity(0.25) : Color.clear)
        )
    }

    private var subtitle: String {
        var parts: [String] = []
        if let name = entry.sourceAppName { parts.append(name) }
        parts.append(DateText.relativeString(entry.lastCopiedAt))
        return parts.joined(separator: " · ")
    }
}

struct EntryIcon: View {
    let entry: ClipEntry
    let store: HistoryStore

    var body: some View {
        switch entry.kind {
        case .color:
            RoundedRectangle(cornerRadius: 5)
                .fill(ContentClassifier.parseColor(entry.text ?? "")?.swiftUIColor ?? .clear)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.primary.opacity(0.2)))
                .padding(3)
        case .image:
            if let url = store.imageURL(for: entry), let image = ThumbnailCache.shared.image(for: url, maxPixel: 64) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        case .files:
            if let path = entry.filePaths.first, FileManager.default.fileExists(atPath: path) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "questionmark.folder").foregroundStyle(.secondary)
            }
        case .text:
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
        }
    }

    private var symbol: String {
        switch entry.textCategory {
        case .link: return "link"
        case .email: return "envelope"
        default: return "text.alignleft"
        }
    }
}

// MARK: - 右のプレビュー

struct PreviewPane: View {
    @ObservedObject var model: PaletteModel
    @FocusState private var editorFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let entry = model.selected {
                if model.mode == .edit {
                    editor
                } else {
                    content(for: entry)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Divider()
                info(for: entry)
            } else {
                Spacer()
                Text("項目がありません")
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    @ViewBuilder
    private func content(for entry: ClipEntry) -> some View {
        switch entry.kind {
        case .text:
            ScrollView {
                Text(String((entry.text ?? "").prefix(20_000)))
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
        case .color:
            VStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 12)
                    .fill(ContentClassifier.parseColor(entry.text ?? "")?.swiftUIColor ?? .clear)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.2)))
                    .frame(height: 140)
                Text(entry.text ?? "")
                    .font(.title3.monospaced())
                    .textSelection(.enabled)
            }
            .padding(20)
        case .image:
            if let url = model.store.imageURL(for: entry), let image = ThumbnailCache.shared.image(for: url, maxPixel: 1400) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(12)
            } else {
                missing("画像ファイルが見つかりません")
            }
        case .files:
            filesPreview(entry)
        }
    }

    @ViewBuilder
    private func filesPreview(_ entry: ClipEntry) -> some View {
        let fm = FileManager.default
        if entry.filePaths.count == 1, let path = entry.filePaths.first {
            if fm.fileExists(atPath: path) {
                // 動画や音声は再生ボタンを押したときだけ再生される。
                FileQuickLookView(url: URL(fileURLWithPath: path))
            } else {
                missing("ファイルが見つかりません\n\(path)")
            }
        } else {
            List(entry.filePaths, id: \.self) { path in
                HStack {
                    if fm.fileExists(atPath: path) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                            .resizable()
                            .frame(width: 18, height: 18)
                    } else {
                        Image(systemName: "questionmark.folder")
                    }
                    Text((path as NSString).lastPathComponent)
                    Spacer()
                    Text((path as NSString).deletingLastPathComponent)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .scrollContentBackground(.hidden)
        }
    }

    private func missing(_ message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title)
                .foregroundStyle(.orange)
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Text("⌘K で Finder で表示・開く・パスをコピーを選べます")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $model.editDraft)
                .font(.system(.body, design: .monospaced))
                .focused($editorFocused)
                .scrollContentBackground(.hidden)
                .padding(8)
                .onAppear { editorFocused = true }
            HStack {
                Text("⌘↩ 保存してコピー　esc 取り消し　↩ 改行")
                Spacer()
                Text("\(model.editDraft.count) / 32,000")
                    .foregroundStyle(model.editDraft.count > ClipLimits.maxTextLength ? Color.red : Color.secondary)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private func info(for entry: ClipEntry) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
            if let app = entry.sourceAppName {
                infoRow("コピー元", app)
            }
            infoRow("最後のコピー", DateText.absoluteString(entry.lastCopiedAt))
            infoRow("最初のコピー", DateText.absoluteString(entry.createdAt))
            infoRow("内容", detail(for: entry))
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).lineLimit(1).truncationMode(.middle)
        }
    }

    private func detail(for entry: ClipEntry) -> String {
        switch entry.kind {
        case .text:
            var s = "テキスト \((entry.text ?? "").count) 文字"
            if entry.hasRichText { s += "（書式あり）" }
            return s
        case .color:
            return "色"
        case .image:
            if let w = entry.imageWidth, let h = entry.imageHeight { return "画像 \(w)×\(h)" }
            return "画像"
        case .files:
            return "ファイル \(entry.filePaths.count) 件"
        }
    }
}

/// ファイルのプレビュー（Quick Look の部品）。
struct FileQuickLookView: NSViewRepresentable {
    let url: URL

    final class Coordinator {
        var url: URL?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> QLPreviewView {
        let view: QLPreviewView = QLPreviewView(frame: .zero, style: .normal)
        view.autostarts = false
        view.shouldCloseWithWindow = false
        view.previewItem = url as NSURL
        context.coordinator.url = url
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            view.previewItem = url as NSURL
        }
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: Coordinator) {
        view.close()
    }
}
