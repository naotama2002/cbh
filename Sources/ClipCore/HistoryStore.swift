import Foundation

/// 履歴のまとめ役。保存・重複のまとめ・ピン留め・削除・期間での整理・検索を受け持つ。
/// メインスレッドから使う前提。中身が変わると `HistoryStore.didChange` を通知する。
public final class HistoryStore {
    public static let didChange = Notification.Name("HistoryStoreDidChange")

    public let directory: URL
    public let imagesDirectory: URL
    private let db: HistoryDatabase
    private let fileManager = FileManager.default

    /// ピン留めした項目（ピン留めした順）。
    public private(set) var pinned: [ClipEntry] = []
    /// ピン留めしていない新しい項目（最大 1,000 件、新しい順）。
    public private(set) var recent: [ClipEntry] = []

    public init(directory: URL) throws {
        self.directory = directory
        self.imagesDirectory = directory.appendingPathComponent("images", isDirectory: true)
        // 自分だけが読めるフォルダにする。
        try fileManager.createDirectory(
            at: imagesDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        db = try HistoryDatabase(url: directory.appendingPathComponent("clipboard.sqlite3"))
        try reload(notify: false)
    }

    public func reload(notify: Bool = true) throws {
        pinned = try db.pinned()
        recent = try db.recentUnpinned(limit: ClipLimits.inMemoryCount)
        if notify {
            NotificationCenter.default.post(name: HistoryStore.didChange, object: self)
        }
    }

    private func reloadQuietly() {
        do {
            try reload()
        } catch {
            NSLog("ClipboardHistory: 履歴の読み込みに失敗: \(error)")
        }
    }

    // MARK: - 追加

    /// 新しいコピーを記録する。同じ内容がすでにあれば、その項目を最新にする。
    @discardableResult
    public func add(_ capture: ClipCapture, now: Date = Date()) -> ClipEntry? {
        do {
            let hash = capture.contentHash
            if let existing = try db.find(hash: hash) {
                try db.touch(id: existing.id, at: now)
                try reload()
                return entry(id: existing.id)
            }
            var fileName: String?
            if capture.kind == .image {
                guard let png = capture.imagePNG, png.count <= ClipLimits.maxImageBytes else { return nil }
                let name = UUID().uuidString + ".png"
                try png.write(to: imagesDirectory.appendingPathComponent(name), options: [.atomic])
                fileName = name
            }
            let saved = try db.insert(capture, imageFileName: fileName, now: now)
            try reload()
            return saved
        } catch {
            NSLog("ClipboardHistory: 記録に失敗: \(error)")
            return nil
        }
    }

    // MARK: - 変更

    /// 貼り付けた項目を最新にする。ピン留めした項目は動かさない。
    public func bump(id: Int64, now: Date = Date()) {
        guard let e = entry(id: id), !e.isPinned else { return }
        try? db.touch(id: id, at: now)
        reloadQuietly()
    }

    public func delete(id: Int64) {
        guard let e = entry(id: id) else { return }
        try? db.delete(id: id)
        if let name = e.imageFileName {
            try? fileManager.removeItem(at: imagesDirectory.appendingPathComponent(name))
        }
        reloadQuietly()
    }

    /// ピン留め以外をすべて消す。
    public func deleteAllUnpinned() {
        if let names = try? db.deleteUnpinned(olderThan: nil) {
            removeImages(names)
        }
        reloadQuietly()
    }

    /// ピン留めする／外す。外した項目は最新になる。
    public func togglePin(id: Int64, now: Date = Date()) {
        guard let e = entry(id: id) else { return }
        do {
            if e.isPinned {
                try db.setPinnedOrder(id: id, order: nil)
                try db.touch(id: id, at: now)
            } else {
                let next = try db.maxPinnedOrder() + 1
                try db.setPinnedOrder(id: id, order: next)
            }
        } catch {
            NSLog("ClipboardHistory: ピン留めの変更に失敗: \(error)")
        }
        reloadQuietly()
    }

    /// テキスト項目を書き換える（⌘E）。32,000 文字まで。
    @discardableResult
    public func updateText(id: Int64, text: String, now: Date = Date()) -> ClipEntry? {
        guard let e = entry(id: id), e.kind == .text || e.kind == .color else { return nil }
        guard text.count <= ClipLimits.maxTextLength,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let kind: ClipKind = ContentClassifier.isColor(text) ? .color : .text
        let hash = ClipCapture.hash(kind: kind, text: text)
        do {
            try db.updateText(id: id, text: text, kind: kind, hash: hash, at: now)
            try reload()
            return entry(id: id)
        } catch {
            NSLog("ClipboardHistory: 編集の保存に失敗: \(error)")
            return nil
        }
    }

    /// 期間を過ぎた項目を消す。ピン留めした項目は残す。
    public func applyRetention(_ period: RetentionPeriod, now: Date = Date()) {
        guard let interval = period.interval else { return }
        let cutoff = now.addingTimeInterval(-interval)
        if let names = try? db.deleteUnpinned(olderThan: cutoff), !names.isEmpty {
            removeImages(names)
        }
        reloadQuietly()
    }

    /// どの項目からも使われていない画像ファイルを消す。
    public func cleanupOrphanImages() {
        guard let used = try? db.allImageFileNames(),
              let files = try? fileManager.contentsOfDirectory(atPath: imagesDirectory.path) else { return }
        for name in files where !used.contains(name) {
            try? fileManager.removeItem(at: imagesDirectory.appendingPathComponent(name))
        }
    }

    private func removeImages(_ names: [String]) {
        for name in names {
            try? fileManager.removeItem(at: imagesDirectory.appendingPathComponent(name))
        }
    }

    // MARK: - 文字認識

    public func entriesNeedingOCR(limit: Int) -> [ClipEntry] {
        (try? db.entriesNeedingOCR(limit: limit)) ?? []
    }

    /// 読み取ったテキストを保存する。テキストが無くても「済み」として記録する。
    public func setOCRText(id: Int64, text: String?) {
        let value = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        try? db.setOCR(id: id, text: (value?.isEmpty ?? true) ? nil : value)
        // 一覧の見た目は変わらないので、通知はせずメモリの中身だけ合わせる。
        if let i = recent.firstIndex(where: { $0.id == id }) { recent[i].ocrText = value }
        if let i = pinned.firstIndex(where: { $0.id == id }) { pinned[i].ocrText = value }
    }

    // MARK: - 読み取り

    public func entry(id: Int64) -> ClipEntry? {
        if let e = pinned.first(where: { $0.id == id }) { return e }
        if let e = recent.first(where: { $0.id == id }) { return e }
        return try? db.entry(id: id)
    }

    public func imageURL(for entry: ClipEntry) -> URL? {
        entry.imageFileName.map { imagesDirectory.appendingPathComponent($0) }
    }

    public func totalCount() -> Int {
        (try? db.count()) ?? 0
    }

    /// 新しい順の全体（順番に貼り付けで使う）。
    public func chronological() -> [ClipEntry] {
        (pinned + recent).sorted { lhs, rhs in
            lhs.lastCopiedAt == rhs.lastCopiedAt ? lhs.id > rhs.id : lhs.lastCopiedAt > rhs.lastCopiedAt
        }
    }

    /// 一覧に出す項目。ピン留めが先、そのあと新しい順。
    /// 3文字以上なら保存済みの全項目（文字認識の結果も含む）から最大 200 件を探し、
    /// それより短ければメモリにある新しい項目だけを探す。
    public func query(_ text: String, filter: ClipFilter) -> [ClipEntry] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let base: [ClipEntry]
        if words.isEmpty {
            base = pinned + recent
        } else if trimmed.count >= ClipLimits.minIndexedQueryLength {
            base = (try? db.search(words: words, limit: ClipLimits.searchResultLimit)) ?? []
        } else {
            base = (pinned + recent).filter { HistoryStore.matches($0, words: words) }
        }
        let filtered = base.filter(filter.matches)
        // ピン留めを先に（順番は保つ）。
        return filtered.filter(\.isPinned) + filtered.filter { !$0.isPinned }
    }

    static func matches(_ entry: ClipEntry, words: [String]) -> Bool {
        let haystacks = [
            entry.text,
            entry.ocrText,
            entry.sourceAppName,
            entry.filePaths.isEmpty ? nil : entry.filePaths.joined(separator: "\n"),
            entry.kind == .image ? entry.title : nil,
        ].compactMap { $0 }
        return words.allSatisfy { word in
            haystacks.contains { $0.localizedCaseInsensitiveContains(word) }
        }
    }
}
