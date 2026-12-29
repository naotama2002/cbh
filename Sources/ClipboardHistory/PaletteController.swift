import AppKit
import Quartz
import SwiftUI
import ClipCore

/// 前のアプリからフォーカスを奪わずにキー入力を受け取れるパネル。
final class PalettePanel: NSPanel {
    var quickLookProvider: QuickLookProvider?

    /// 標準の初期化子で作ってから見た目を整える（初期化子は親クラスのものをそのまま使う）。
    static func make() -> PalettePanel {
        let panel = PalettePanel(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 480),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.minSize = NSSize(width: 640, height: 380)
        return panel
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // Quick Look のパネルにデータを渡す（レスポンダチェーン経由）。
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        quickLookProvider != nil
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = quickLookProvider
        panel.delegate = quickLookProvider
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
}

final class QuickLookProvider: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    var urls: [URL] = []

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        urls.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        urls[index] as NSURL
    }
}

final class PaletteController: NSObject, NSWindowDelegate {
    private unowned let app: AppDelegate
    let model: PaletteModel
    private let panel = PalettePanel.make()
    private let quickLook = QuickLookProvider()
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var storeObserver: NSObjectProtocol?

    private var store: HistoryStore { app.store }

    init(app: AppDelegate) {
        self.app = app
        self.model = PaletteModel(store: app.store, settings: app.settings)
        super.init()
        panel.quickLookProvider = quickLook
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: PaletteView(model: model, controller: self))
        storeObserver = NotificationCenter.default.addObserver(
            forName: HistoryStore.didChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.panel.isVisible else { return }
            self.model.reload()
        }
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        isVisible ? close() : show()
    }

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }
        model.resetForOpen()
        positionPanel()
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
        model.focusToken += 1
    }

    func close() {
        removeKeyMonitor()
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible {
            QLPreviewPanel.shared().orderOut(nil)
        }
        panel.orderOut(nil)
        model.mode = .list
    }

    private func positionPanel() {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            panel.center()
            return
        }
        let size = panel.frame.size
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2 + visible.height * 0.08
        )
        panel.setFrameOrigin(origin)
    }

    func windowDidResignKey(_ notification: Notification) {
        // Quick Look を出している間は閉じない。
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { return }
        if panel.isVisible { close() }
    }

    // MARK: - キー操作

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            return self.handleKey(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private enum Key {
        static let returnKey: UInt16 = 36
        static let enter: UInt16 = 76
        static let escape: UInt16 = 53
        static let up: UInt16 = 126
        static let down: UInt16 = 125
    }

    /// 処理したら true（イベントはそこで止める）。
    func handleKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let ch = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let isReturn = event.keyCode == Key.returnKey || event.keyCode == Key.enter

        switch model.mode {
        case .edit:
            if event.keyCode == Key.escape {
                model.cancelEdit()
                return true
            }
            if isReturn && mods == .command {
                saveEdit()
                return true
            }
            return false  // ↩ は改行として入力欄へ

        case .actions, .filters:
            switch event.keyCode {
            case Key.escape: model.closeOverlay()
            case Key.up: model.moveOverlay(-1)
            case Key.down: model.moveOverlay(1)
            case Key.returnKey, Key.enter: chooseOverlayItem(model.overlayIndex)
            default: break
            }
            return true

        case .list:
            break
        }

        switch event.keyCode {
        case Key.escape:
            if !model.query.isEmpty {
                model.query = ""
            } else {
                close()
            }
            return true
        case Key.up:
            model.move(-1)
            return true
        case Key.down:
            model.move(1)
            return true
        default:
            break
        }

        if isReturn {
            switch mods {
            case []: perform(model.primaryAction)
            case [.command]: perform(model.secondaryAction)
            case [.control, .command]: perform(.pastePlainText)
            case [.option]: perform(.pasteKeepOpen)
            default: break
            }
            return true
        }

        if mods == [.command] {
            switch ch {
            case "p": perform(.filter)
            case ".": perform(.togglePin)
            case "e": perform(.edit)
            case "f": perform(.showInFinder)
            case "y": perform(.quickLook)
            case "k": model.openOverlay(.actions)
            case "1", "2", "3", "4", "5", "6", "7", "8", "9", "0":
                let index = ch == "0" ? 9 : (Int(ch) ?? 1) - 1
                if let entry = model.pinnedEntry(at: index) {
                    perform(model.primaryAction, entry: entry)
                }
            default:
                return false  // ⌘A・⌘C・⌘V などは検索欄へ
            }
            return true
        }
        if mods == [.shift, .command], ch == "t" {
            perform(.copyText)
            return true
        }
        if mods == [.control], ch == "x" {
            perform(.delete)
            return true
        }
        if mods == [.control, .shift], ch == "x" {
            perform(.deleteAll)
            return true
        }
        return false
    }

    func chooseOverlayItem(_ index: Int) {
        switch model.mode {
        case .actions:
            let actions = model.availableActions
            guard index < actions.count else { return }
            model.closeOverlay()
            perform(actions[index])
        case .filters:
            let filters = ClipFilter.allCases
            guard index < filters.count else { return }
            model.filter = filters[index]
            model.closeOverlay()
        default:
            break
        }
    }

    // MARK: - 操作

    func perform(_ action: PaletteAction, entry explicitEntry: ClipEntry? = nil) {
        let entry = explicitEntry ?? model.selected
        guard model.isAvailable(action, for: entry) else { return }

        switch action {
        case .paste:
            paste(entry, plainText: false, keepOpen: false)
        case .pastePlainText:
            paste(entry, plainText: true, keepOpen: false)
        case .pasteKeepOpen:
            paste(entry, plainText: false, keepOpen: true)
        case .copy:
            copyOnly(entry)
        case .filter:
            model.openOverlay(.filters)
        case .togglePin:
            if let entry {
                store.togglePin(id: entry.id)
                model.selectedID = entry.id
            }
        case .edit:
            model.beginEdit()
        case .copyText:
            if let entry { copyRecognizedText(entry) }
        case .showInFinder:
            if let entry {
                let urls = PasteActions.fileURLs(for: entry, store: store).filter {
                    FileManager.default.fileExists(atPath: $0.path)
                }
                if urls.isEmpty {
                    model.showToast("ファイルが見つかりません")
                } else {
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
            }
        case .open:
            if let entry {
                for url in PasteActions.fileURLs(for: entry, store: store) where FileManager.default.fileExists(atPath: url.path) {
                    NSWorkspace.shared.open(url)
                }
            }
        case .copyPath:
            if let entry {
                let paths = PasteActions.fileURLs(for: entry, store: store).map(\.path).joined(separator: "\n")
                PasteboardIO.writePlainString(paths)
                model.showToast("パスをコピーしました")
            }
        case .quickLook:
            if let entry { toggleQuickLook(entry) }
        case .delete:
            if let entry { delete(entry) }
        case .deleteAll:
            if model.confirmDeleteAll() {
                store.deleteAllUnpinned()
                model.showToast("ピン留め以外を削除しました")
            }
        }
    }

    private func paste(_ entry: ClipEntry?, plainText: Bool, keepOpen: Bool) {
        guard let entry else { return }
        guard PasteActions.contentAvailable(entry, store: store) else {
            model.showToast("ファイルが見つかりません。⌘K から Finder で表示やパスのコピーを選べます")
            return
        }
        let changeCount = PasteboardIO.write(entry, plainText: plainText, imageURL: store.imageURL(for: entry))
        app.didWritePasteboard(changeCount: changeCount)

        guard Paster.isTrusted else {
            if !keepOpen { store.bump(id: entry.id); close() }
            HUD.show("アクセシビリティが未許可のため、クリップボードにコピーしました")
            Paster.requestTrust()
            return
        }

        if keepOpen {
            // パレットを開いたまま、元のアプリへ直接 ⌘V を送る。履歴の順番は変えない。
            if let pid = previousApp?.processIdentifier {
                Paster.sendPaste(toPid: pid)
                model.showToast("貼り付けました")
            } else {
                model.showToast("貼り付け先のアプリが分からないため、コピーだけしました")
            }
            return
        }

        store.bump(id: entry.id)
        let target = previousApp
        close()
        let needsActivation = target.map { !$0.isActive } ?? false
        if needsActivation { _ = target?.activate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + (needsActivation ? 0.2 : 0.05)) {
            Paster.sendPaste()
        }
    }

    private func copyOnly(_ entry: ClipEntry?) {
        guard let entry else { return }
        guard PasteActions.contentAvailable(entry, store: store) else {
            model.showToast("ファイルが見つかりません")
            return
        }
        let changeCount = PasteboardIO.write(entry, plainText: false, imageURL: store.imageURL(for: entry))
        app.didWritePasteboard(changeCount: changeCount)
        store.bump(id: entry.id)
        close()
    }

    private func copyRecognizedText(_ entry: ClipEntry) {
        model.showToast("文字を読み取っています…")
        app.ocr.recognizeNow(entry) { [weak self] text in
            guard let self else { return }
            if text.isEmpty {
                self.model.showToast("文字が見つかりません")
            } else {
                PasteboardIO.writePlainString(text)
                self.model.showToast("読み取った文字をコピーしました")
            }
        }
    }

    private func delete(_ entry: ClipEntry) {
        let index = model.items.firstIndex { $0.id == entry.id } ?? 0
        store.delete(id: entry.id)
        model.reload()
        if !model.items.isEmpty {
            model.selectedID = model.items[min(index, model.items.count - 1)].id
        }
    }

    private func saveEdit() {
        guard let entry = model.selected else { return }
        let draft = model.editDraft
        guard draft.count <= ClipLimits.maxTextLength else {
            model.showToast("32,000 文字までです")
            return
        }
        guard let updated = store.updateText(id: entry.id, text: draft) else {
            model.showToast("保存できませんでした")
            return
        }
        let changeCount = PasteboardIO.write(updated, plainText: false, imageURL: nil)
        app.didWritePasteboard(changeCount: changeCount)
        model.mode = .list
        model.reload()
        model.selectedID = updated.id
        model.focusToken += 1
        model.showToast("保存してコピーしました")
    }

    private func toggleQuickLook(_ entry: ClipEntry) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
            return
        }
        let urls = PasteActions.fileURLs(for: entry, store: store).filter {
            FileManager.default.fileExists(atPath: $0.path)
        }
        guard !urls.isEmpty else {
            model.showToast("プレビューできるファイルがありません")
            return
        }
        quickLook.urls = urls
        panel.makeKeyAndOrderFront(nil)
        panel.reloadData()
    }

    // MARK: - ドラッグで他のアプリへ

    /// ドラッグはいつもコピー扱い。項目は履歴に残る。
    func dragProvider(for entry: ClipEntry) -> NSItemProvider {
        switch entry.kind {
        case .text, .color:
            return NSItemProvider(object: (entry.text ?? "") as NSString)
        case .image, .files:
            if let url = PasteActions.fileURLs(for: entry, store: store).first,
               let provider = NSItemProvider(contentsOf: url) {
                return provider
            }
            return NSItemProvider()
        }
    }
}
