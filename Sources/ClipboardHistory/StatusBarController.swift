import AppKit
import ClipCore

/// メニューバーのアイコンとメニュー。
final class StatusBarController: NSObject, NSMenuDelegate {
    private unowned let app: AppDelegate
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()

    init(app: AppDelegate) {
        self.app = app
        super.init()
        menu.delegate = self
        item.menu = menu
        refresh()
    }

    func refresh() {
        let enabled = app.settings.value.historyEnabled
        let symbol = enabled ? "doc.on.clipboard" : "clipboard"
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "クリップボード履歴")
        item.button?.appearsDisabled = !enabled
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let settings = app.settings.value

        var openTitle = "クリップボード履歴を開く"
        if let shortcut = settings.historyShortcut {
            openTitle += "　\(shortcut.displayString)"
        }
        let open = NSMenuItem(title: openTitle, action: #selector(openHistory), keyEquivalent: "")
        open.target = self
        open.isEnabled = settings.historyEnabled
        menu.addItem(open)

        let toggle = NSMenuItem(
            title: settings.historyEnabled ? "記録を止める" : "記録を再開する",
            action: #selector(toggleRecording),
            keyEquivalent: ""
        )
        toggle.target = self
        menu.addItem(toggle)

        menu.addItem(.separator())

        if !Paster.isTrusted {
            let permit = NSMenuItem(title: "貼り付けを許可（アクセシビリティ）…", action: #selector(openAccessibility), keyEquivalent: "")
            permit.target = self
            menu.addItem(permit)
        }

        let prefs = NSMenuItem(title: "設定…", action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "終了", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func openHistory() {
        // メニューが閉じてから開く。
        DispatchQueue.main.async { self.app.openPalette() }
    }

    @objc private func toggleRecording() {
        app.toggleRecording()
    }

    @objc private func openAccessibility() {
        Paster.requestTrust()
        Paster.openAccessibilitySettings()
    }

    @objc private func openSettings() {
        app.showSettings()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
