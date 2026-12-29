import Foundation

enum AppPaths {
    /// ~/Library/Application Support/ClipboardHistory
    /// Caches ではないので Time Machine のバックアップに入り、macOS が勝手に消すこともない。
    static var dataDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ClipboardHistory", isDirectory: true)
    }
}
