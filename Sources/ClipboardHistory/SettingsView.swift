import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import ClipCore

final class SettingsWindowController: NSWindowController {
    convenience init(app: AppDelegate) {
        let hosting = NSHostingController(rootView: SettingsView(settings: app.settings, app: app))
        let window = NSWindow(contentViewController: hosting)
        window.title = "クリップボード履歴の設定"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        self.init(window: window)
    }
}

enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func set(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("ClipboardHistory: ログイン項目の変更に失敗: \(error)")
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: SettingsModel
    let app: AppDelegate

    @State private var accessibilityGranted = Paster.isTrusted
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var selectedExcluded: String?
    @State private var entryCount = 0

    var body: some View {
        Form {
            Section("クリップボード履歴") {
                Toggle("クリップボード履歴を有効にする", isOn: $settings.value.historyEnabled)
                LabeledContent("履歴を開くショートカット") {
                    shortcutEditor($settings.value.historyShortcut)
                }
                LabeledContent("順番に貼り付けるショートカット") {
                    shortcutEditor($settings.value.pasteSequentiallyShortcut)
                }
                Picker("履歴を残す期間", selection: $settings.value.retention) {
                    ForEach(RetentionPeriod.allCases, id: \.self) { period in
                        Text(period.label).tag(period)
                    }
                }
                Picker("↩ キーの動作", selection: $settings.value.defaultAction) {
                    ForEach(DefaultAction.allCases, id: \.self) { action in
                        Text(action.label).tag(action)
                    }
                }
                Toggle("画像と PDF の中の文字も検索する", isOn: $settings.value.ocrEnabled)
                Text("文字の読み取りはこの Mac の中だけで行い、キーボードやマウスを触っていないときに少しずつ進めます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("秘密情報") {
                Picker("API トークンや秘密鍵らしいコピー", selection: $settings.value.secretHandling) {
                    ForEach(SecretHandling.allCases, id: \.self) { handling in
                        Text(handling.label).tag(handling)
                    }
                }
                Text("GitHub・AWS・Slack・OpenAI などのトークン、秘密鍵、接続文字列のパスワードを見つけます。見つける規則は azu さんの secretlint のおすすめ規則を移植したものです。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("記録しないアプリ") {
                List(selection: $selectedExcluded) {
                    ForEach(settings.value.excludedApps) { excluded in
                        HStack {
                            Text(excluded.name)
                            Spacer()
                            Text(excluded.bundleID)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .tag(excluded.bundleID)
                    }
                }
                .frame(height: 130)
                HStack {
                    Button("アプリを追加…") { addExcludedApp() }
                    Button("削除") { removeExcludedApp() }
                        .disabled(selectedExcluded == nil)
                }
                Text("パスワード管理アプリが「機密」の印を付けたコピーは、ここに入れなくても記録しません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("権限と起動") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("アクセシビリティ")
                        Text("選んだ項目を前のアプリに貼り付けるのに使います。許可しなくても、コピーまではできます。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(accessibilityGranted ? "許可済み" : "未許可")
                        .foregroundStyle(accessibilityGranted ? Color.green : Color.orange)
                    Button("設定を開く") {
                        Paster.requestTrust()
                        Paster.openAccessibilitySettings()
                    }
                }
                Toggle("ログイン時に起動", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) {
                        LoginItem.set(launchAtLogin)
                    }
                Text("新しい macOS では「他のアプリからのペースト」を聞かれることがあります。裏で記録し続けるには「常に許可」を選んでください。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("データ") {
                LabeledContent("保存場所") {
                    Text(AppPaths.dataDirectory.path)
                        .font(.caption)
                        .textSelection(.enabled)
                        .lineLimit(2)
                }
                LabeledContent("保存している項目") {
                    Text("\(entryCount) 件")
                }
                HStack {
                    Button("Finder で表示") {
                        NSWorkspace.shared.activateFileViewerSelecting([AppPaths.dataDirectory])
                    }
                    Spacer()
                    Button("履歴を消去…", role: .destructive) { confirmClear() }
                }
                Text("ピン留めした項目は消去されません。このアプリは外部と通信しません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 580, height: 760)
        .onAppear(perform: refreshStatus)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            refreshStatus()
        }
    }

    private func shortcutEditor(_ binding: Binding<KeyShortcut?>) -> some View {
        HStack(spacing: 6) {
            ShortcutField(shortcut: binding)
                .frame(width: 150, height: 24)
            Button("なし") { binding.wrappedValue = nil }
                .disabled(binding.wrappedValue == nil)
        }
    }

    private func refreshStatus() {
        accessibilityGranted = Paster.isTrusted
        entryCount = app.store.totalCount()
    }

    private func addExcludedApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "追加"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier,
                  !settings.value.excludedApps.contains(where: { $0.bundleID == bundleID }) else { continue }
            let name = FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: "")
            settings.value.excludedApps.append(ExcludedApp(bundleID: bundleID, name: name))
        }
    }

    private func removeExcludedApp() {
        guard let selectedExcluded else { return }
        settings.value.excludedApps.removeAll { $0.bundleID == selectedExcluded }
        self.selectedExcluded = nil
    }

    private func confirmClear() {
        let alert = NSAlert()
        alert.messageText = "履歴を消去しますか？"
        alert.informativeText = "ピン留めした項目は残ります。消去した項目は元に戻せません。"
        alert.addButton(withTitle: "消去")
        alert.addButton(withTitle: "キャンセル")
        alert.alertStyle = .warning
        if alert.runModal() == .alertFirstButtonReturn {
            app.store.deleteAllUnpinned()
            refreshStatus()
        }
    }
}

// MARK: - ショートカットの入力欄

struct ShortcutField: NSViewRepresentable {
    @Binding var shortcut: KeyShortcut?

    func makeNSView(context: Context) -> ShortcutRecorderView {
        let view = ShortcutRecorderView()
        view.shortcut = shortcut
        view.onChange = { shortcut = $0 }
        return view
    }

    func updateNSView(_ view: ShortcutRecorderView, context: Context) {
        if view.shortcut != shortcut {
            view.shortcut = shortcut
        }
        view.onChange = { shortcut = $0 }
    }
}

/// クリックしてからキーを押すと、そのショートカットを覚える。
/// ⌫ で「なし」、esc で取り消し。⌘・⌃・⌥ のどれかを含むか、F キーが必要。
final class ShortcutRecorderView: NSView {
    var shortcut: KeyShortcut? {
        didSet { updateLabel() }
    }
    var onChange: ((KeyShortcut?) -> Void)?

    private let label = NSTextField(labelWithString: "")
    private var recording = false {
        didSet {
            guard recording != oldValue else { return }
            if recording {
                HotKeyCenter.shared.suspend()
            } else {
                HotKeyCenter.shared.resume()
            }
            updateLabel()
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.borderWidth = 1
        label.alignment = .center
        label.font = .systemFont(ofSize: 12)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
        ])
        updateLabel()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) は使わない")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 150, height: 24)
    }

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        recording = true
    }

    override func resignFirstResponder() -> Bool {
        recording = false
        return super.resignFirstResponder()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLabel()
    }

    private func updateLabel() {
        if recording {
            label.stringValue = "キーを押してください…"
            label.textColor = .secondaryLabelColor
        } else if let shortcut {
            label.stringValue = shortcut.displayString
            label.textColor = .labelColor
        } else {
            label.stringValue = "クリックして設定"
            label.textColor = .tertiaryLabelColor
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = (recording ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        record(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else {
            super.keyDown(with: event)
            return
        }
        record(event)
    }

    private func record(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53 {  // esc
            finish()
            return
        }
        if (event.keyCode == 51 || event.keyCode == 117) && mods.isEmpty {  // ⌫ / ⌦
            shortcut = nil
            onChange?(nil)
            finish()
            return
        }
        let hasStrongModifier = mods.contains(.command) || mods.contains(.control) || mods.contains(.option)
        guard hasStrongModifier || ShortcutRecorderView.functionKeys[event.keyCode] != nil else {
            NSSound.beep()
            return
        }
        var carbon: UInt32 = 0
        if mods.contains(.command) { carbon |= KeyShortcut.commandFlag }
        if mods.contains(.shift) { carbon |= KeyShortcut.shiftFlag }
        if mods.contains(.option) { carbon |= KeyShortcut.optionFlag }
        if mods.contains(.control) { carbon |= KeyShortcut.controlFlag }
        let recorded = KeyShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: carbon, key: ShortcutRecorderView.keyName(for: event))
        shortcut = recorded
        onChange?(recorded)
        finish()
    }

    private func finish() {
        recording = false
        window?.makeFirstResponder(nil)
    }

    private static let functionKeys: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    private static let specialKeys: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
    ]

    static func keyName(for event: NSEvent) -> String {
        if let name = functionKeys[event.keyCode] ?? specialKeys[event.keyCode] {
            return name
        }
        let chars = event.charactersIgnoringModifiers ?? ""
        return chars.isEmpty ? "#\(event.keyCode)" : chars.uppercased()
    }
}
