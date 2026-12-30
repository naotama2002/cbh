import AppKit
import Combine
import ClipCore

/// 設定を保持し、変わるたびに保存する。
final class SettingsModel: ObservableObject {
    @Published var value: ClipSettings {
        didSet { value.save(to: .standard) }
    }

    init() {
        value = ClipSettings.load(from: .standard)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var store: HistoryStore!
    let settings = SettingsModel()
    private(set) var monitor: PasteboardMonitor!
    private(set) var palette: PaletteController!
    private(set) var ocr: OCRService!
    private var statusBar: StatusBarController!
    private var settingsWindow: SettingsWindowController?
    private let sequencer = PasteSequencer()
    private var retentionTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    private enum HotKeyID {
        static let history: UInt32 = 1
        static let pasteSequentially: UInt32 = 2
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            store = try HistoryStore(directory: AppPaths.dataDirectory)
        } catch {
            let alert = NSAlert()
            alert.messageText = "履歴を保存する場所を準備できませんでした"
            alert.informativeText = "\(error)"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        monitor = PasteboardMonitor(store: store)
        monitor.onNewCopy = { [weak self] in self?.sequencer.reset() }
        monitor.onSecretDetected = { findings, handling in
            // 見つかった値そのものは出さず、種類だけ知らせる。
            let kinds = Array(Set(findings.map(\.label))).sorted().prefix(2).joined(separator: "、")
            switch handling {
            case .mask:
                HUD.show("\(kinds)らしい部分を伏せ字にして残しました", duration: 2.5)
            default:
                HUD.show("\(kinds)らしいので、履歴に残しませんでした", duration: 2.5)
            }
        }
        palette = PaletteController(app: self)
        ocr = OCRService(store: store)
        statusBar = StatusBarController(app: self)

        applySettings(settings.value)
        settings.$value
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] newValue in
                // didSet より前に届くので、次の周回で反映する。
                DispatchQueue.main.async { self?.applySettings(newValue) }
            }
            .store(in: &cancellables)

        retentionTimer = Timer.scheduledTimer(withTimeInterval: 3_600, repeats: true) { [weak self] _ in
            self?.runRetention()
        }
        store.cleanupOrphanImages()

        // 初回だけ、貼り付けに必要なアクセシビリティの許可を案内する。
        let promptedKey = "ClipboardHistory.didPromptAccessibility"
        if !Paster.isTrusted && !UserDefaults.standard.bool(forKey: promptedKey) {
            UserDefaults.standard.set(true, forKey: promptedKey)
            Paster.requestTrust()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeyCenter.shared.unregisterAll()
    }

    // MARK: - 設定の反映

    private func applySettings(_ s: ClipSettings) {
        monitor.excludedBundleIDs = s.excludedBundleIDs
        monitor.secretHandling = s.secretHandling
        monitor.isEnabled = s.historyEnabled
        ocr.isEnabled = s.historyEnabled && s.ocrEnabled
        registerHotKeys(s)
        runRetention()
        statusBar.refresh()
        if !s.historyEnabled, palette.isVisible {
            palette.close()
        }
    }

    /// 履歴を切ると、関連するショートカットも外す（Tinycast と同じ）。
    private func registerHotKeys(_ s: ClipSettings) {
        let center = HotKeyCenter.shared
        center.unregisterAll()
        guard s.historyEnabled else { return }
        if let shortcut = s.historyShortcut {
            center.register(id: HotKeyID.history, shortcut: shortcut) { [weak self] in
                self?.palette.toggle()
            }
        }
        if let shortcut = s.pasteSequentiallyShortcut {
            center.register(id: HotKeyID.pasteSequentially, shortcut: shortcut) { [weak self] in
                self?.pasteSequentially()
            }
        }
    }

    private func runRetention() {
        store.applyRetention(settings.value.retention)
    }

    // MARK: - 操作

    func openPalette() {
        guard settings.value.historyEnabled else {
            HUD.show("クリップボード履歴は止めています")
            return
        }
        palette.show()
    }

    func showSettings() {
        palette.close()
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(app: self)
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.window?.center()
        settingsWindow?.showWindow(nil)
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
    }

    func toggleRecording() {
        settings.value.historyEnabled.toggle()
    }

    /// 過去のコピーを、パレットを開かずに新しい順に1つずつ貼り付ける。
    func pasteSequentially() {
        switch sequencer.next(from: store.chronological()) {
        case .exhausted:
            HUD.show("これ以上貼り付ける項目はありません")
        case .entry(let entry):
            guard PasteActions.contentAvailable(entry, store: store) else {
                HUD.show("ファイルが見つかりません: \(entry.title)")
                return
            }
            let changeCount = PasteboardIO.write(entry, plainText: false, imageURL: store.imageURL(for: entry))
            monitor.ignore(changeCount: changeCount)
            if !Paster.sendPaste() {
                // キー操作を送れなかったときは、クリップボードに置いたまま次の押下でやり直す。
                sequencer.retryLast()
                HUD.show("アクセシビリティが未許可のため、クリップボードに置きました")
            }
        }
    }

    /// 自分で書き込んだ内容を履歴に記録しないようにする。
    func didWritePasteboard(changeCount: Int) {
        monitor.ignore(changeCount: changeCount)
    }
}
