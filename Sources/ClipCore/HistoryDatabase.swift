import Foundation
import SQLite3

public enum DatabaseError: Error, CustomStringConvertible {
    case open(String)
    case prepare(String)
    case step(String)

    public var description: String {
        switch self {
        case .open(let m): return "データベースを開けません: \(m)"
        case .prepare(let m): return "SQL の準備に失敗: \(m)"
        case .step(let m): return "SQL の実行に失敗: \(m)"
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// sqlite3 の文を包む小さなクラス。
final class Statement {
    let handle: OpaquePointer
    private let db: OpaquePointer

    init(db: OpaquePointer, sql: String) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw DatabaseError.prepare("\(String(cString: sqlite3_errmsg(db))) — \(sql)")
        }
        self.handle = stmt
        self.db = db
    }

    deinit {
        sqlite3_finalize(handle)
    }

    func bind(_ index: Int32, text: String?) {
        if let text {
            sqlite3_bind_text(handle, index, text, -1, SQLITE_TRANSIENT)
        } else {
            sqlite3_bind_null(handle, index)
        }
    }

    func bind(_ index: Int32, blob: Data?) {
        guard let blob else {
            sqlite3_bind_null(handle, index)
            return
        }
        if blob.isEmpty {
            sqlite3_bind_zeroblob(handle, index, 0)
            return
        }
        blob.withUnsafeBytes { raw in
            _ = sqlite3_bind_blob(handle, index, raw.baseAddress, Int32(blob.count), SQLITE_TRANSIENT)
        }
    }

    func bind(_ index: Int32, int: Int64?) {
        if let int {
            sqlite3_bind_int64(handle, index, int)
        } else {
            sqlite3_bind_null(handle, index)
        }
    }

    func bind(_ index: Int32, double: Double) {
        sqlite3_bind_double(handle, index, double)
    }

    /// 行があれば true、終わりなら false。
    @discardableResult
    func step() throws -> Bool {
        let result = sqlite3_step(handle)
        switch result {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw DatabaseError.step(String(cString: sqlite3_errmsg(db)))
        }
    }

    func isNull(_ column: Int32) -> Bool {
        sqlite3_column_type(handle, column) == SQLITE_NULL
    }

    func text(_ column: Int32) -> String? {
        guard !isNull(column), let c = sqlite3_column_text(handle, column) else { return nil }
        return String(cString: c)
    }

    func blob(_ column: Int32) -> Data? {
        guard !isNull(column) else { return nil }
        let count = Int(sqlite3_column_bytes(handle, column))
        guard count > 0, let pointer = sqlite3_column_blob(handle, column) else { return Data() }
        return Data(bytes: pointer, count: count)
    }

    func int(_ column: Int32) -> Int64? {
        guard !isNull(column) else { return nil }
        return sqlite3_column_int64(handle, column)
    }

    func double(_ column: Int32) -> Double {
        sqlite3_column_double(handle, column)
    }
}

/// 履歴を保存する SQLite データベース（clipboard.sqlite3）。
/// メインスレッドから使う前提。
public final class HistoryDatabase {
    private var db: OpaquePointer?

    static let columns = """
    id, kind, text, rtf, html, image_file, image_w, image_h, file_paths, \
    source_bundle, source_name, created_at, last_copied_at, pinned_order, content_hash, ocr_text
    """

    public init(url: URL) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "不明なエラー"
            sqlite3_close(handle)
            throw DatabaseError.open(message)
        }
        db = handle
        try exec("PRAGMA journal_mode=WAL;")
        try exec("PRAGMA synchronous=NORMAL;")
        try migrate()
    }

    deinit {
        sqlite3_close(db)
    }

    private var connection: OpaquePointer {
        db!
    }

    func exec(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(connection, sql, nil, nil, &error) != SQLITE_OK {
            let message = error.map { String(cString: $0) } ?? "不明なエラー"
            sqlite3_free(error)
            throw DatabaseError.step(message)
        }
    }

    private func prepare(_ sql: String) throws -> Statement {
        try Statement(db: connection, sql: sql)
    }

    private func migrate() throws {
        try exec("""
        CREATE TABLE IF NOT EXISTS entries (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            kind TEXT NOT NULL,
            text TEXT,
            rtf BLOB,
            html BLOB,
            image_file TEXT,
            image_w INTEGER,
            image_h INTEGER,
            file_paths TEXT,
            source_bundle TEXT,
            source_name TEXT,
            created_at REAL NOT NULL,
            last_copied_at REAL NOT NULL,
            pinned_order INTEGER,
            content_hash TEXT NOT NULL UNIQUE,
            ocr_text TEXT,
            ocr_done INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_entries_last ON entries(last_copied_at DESC);
        CREATE INDEX IF NOT EXISTS idx_entries_pinned ON entries(pinned_order);
        PRAGMA user_version = 1;
        """)
    }

    // MARK: - 変換

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes]
        return e
    }()

    private static func encodePaths(_ paths: [String]) -> String? {
        guard !paths.isEmpty, let data = try? encoder.encode(paths) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func decodePaths(_ text: String?) -> [String] {
        guard let text, let data = text.data(using: .utf8),
              let paths = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return paths
    }

    private func entry(from s: Statement) -> ClipEntry {
        ClipEntry(
            id: s.int(0) ?? 0,
            kind: ClipKind(rawValue: s.text(1) ?? "") ?? .text,
            text: s.text(2),
            rtfData: s.blob(3),
            htmlData: s.blob(4),
            imageFileName: s.text(5),
            imageWidth: s.int(6).map(Int.init),
            imageHeight: s.int(7).map(Int.init),
            filePaths: HistoryDatabase.decodePaths(s.text(8)),
            sourceBundleID: s.text(9),
            sourceAppName: s.text(10),
            createdAt: Date(timeIntervalSince1970: s.double(11)),
            lastCopiedAt: Date(timeIntervalSince1970: s.double(12)),
            pinnedOrder: s.int(13).map(Int.init),
            contentHash: s.text(14) ?? "",
            ocrText: s.text(15)
        )
    }

    private func entries(_ s: Statement) throws -> [ClipEntry] {
        var result: [ClipEntry] = []
        while try s.step() {
            result.append(entry(from: s))
        }
        return result
    }

    // MARK: - 読み取り

    public func entry(id: Int64) throws -> ClipEntry? {
        let s = try prepare("SELECT \(Self.columns) FROM entries WHERE id = ?")
        s.bind(1, int: id)
        return try entries(s).first
    }

    public func find(hash: String) throws -> ClipEntry? {
        let s = try prepare("SELECT \(Self.columns) FROM entries WHERE content_hash = ?")
        s.bind(1, text: hash)
        return try entries(s).first
    }

    public func pinned() throws -> [ClipEntry] {
        try entries(prepare("SELECT \(Self.columns) FROM entries WHERE pinned_order IS NOT NULL ORDER BY pinned_order"))
    }

    public func recentUnpinned(limit: Int) throws -> [ClipEntry] {
        let s = try prepare("""
        SELECT \(Self.columns) FROM entries WHERE pinned_order IS NULL
        ORDER BY last_copied_at DESC, id DESC LIMIT ?
        """)
        s.bind(1, int: Int64(limit))
        return try entries(s)
    }

    public func count() throws -> Int {
        let s = try prepare("SELECT COUNT(*) FROM entries")
        try s.step()
        return Int(s.int(0) ?? 0)
    }

    /// すべての語を含む項目を探す（大文字小文字は区別しない）。ピン留めを先に、新しい順。
    public func search(words: [String], limit: Int) throws -> [ClipEntry] {
        guard !words.isEmpty else { return [] }
        let fields = ["text", "ocr_text", "source_name", "file_paths"]
        let clause = words.map { _ in
            "(" + fields.map { "\($0) LIKE ? ESCAPE '\\'" }.joined(separator: " OR ") + ")"
        }.joined(separator: " AND ")
        let s = try prepare("""
        SELECT \(Self.columns) FROM entries WHERE \(clause)
        ORDER BY (pinned_order IS NULL), pinned_order, last_copied_at DESC, id DESC LIMIT ?
        """)
        var index: Int32 = 1
        for word in words {
            let pattern = "%" + HistoryDatabase.escapeLike(word) + "%"
            for _ in fields {
                s.bind(index, text: pattern)
                index += 1
            }
        }
        s.bind(index, int: Int64(limit))
        return try entries(s)
    }

    static func escapeLike(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    public func maxPinnedOrder() throws -> Int {
        let s = try prepare("SELECT MAX(pinned_order) FROM entries")
        try s.step()
        return Int(s.int(0) ?? 0)
    }

    /// 文字認識がまだの画像・ファイル項目。
    public func entriesNeedingOCR(limit: Int) throws -> [ClipEntry] {
        let s = try prepare("""
        SELECT \(Self.columns) FROM entries
        WHERE ocr_done = 0 AND kind IN ('image', 'files')
        ORDER BY last_copied_at DESC LIMIT ?
        """)
        s.bind(1, int: Int64(limit))
        return try entries(s)
    }

    public func allImageFileNames() throws -> Set<String> {
        let s = try prepare("SELECT image_file FROM entries WHERE image_file IS NOT NULL")
        var names = Set<String>()
        while try s.step() {
            if let name = s.text(0) { names.insert(name) }
        }
        return names
    }

    // MARK: - 書き込み

    public func insert(_ capture: ClipCapture, imageFileName: String?, now: Date) throws -> ClipEntry {
        let s = try prepare("""
        INSERT INTO entries (kind, text, rtf, html, image_file, image_w, image_h, file_paths,
            source_bundle, source_name, created_at, last_copied_at, pinned_order, content_hash)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?)
        """)
        s.bind(1, text: capture.kind.rawValue)
        s.bind(2, text: capture.text)
        s.bind(3, blob: capture.rtfData)
        s.bind(4, blob: capture.htmlData)
        s.bind(5, text: imageFileName)
        s.bind(6, int: capture.imageWidth.map(Int64.init))
        s.bind(7, int: capture.imageHeight.map(Int64.init))
        s.bind(8, text: HistoryDatabase.encodePaths(capture.filePaths))
        s.bind(9, text: capture.sourceBundleID)
        s.bind(10, text: capture.sourceAppName)
        s.bind(11, double: now.timeIntervalSince1970)
        s.bind(12, double: now.timeIntervalSince1970)
        s.bind(13, text: capture.contentHash)
        try s.step()
        let id = sqlite3_last_insert_rowid(connection)
        guard let saved = try entry(id: id) else {
            throw DatabaseError.step("追加した項目を読み戻せません")
        }
        return saved
    }

    public func touch(id: Int64, at date: Date) throws {
        let s = try prepare("UPDATE entries SET last_copied_at = ? WHERE id = ?")
        s.bind(1, double: date.timeIntervalSince1970)
        s.bind(2, int: id)
        try s.step()
    }

    public func setPinnedOrder(id: Int64, order: Int?) throws {
        let s = try prepare("UPDATE entries SET pinned_order = ? WHERE id = ?")
        s.bind(1, int: order.map(Int64.init))
        s.bind(2, int: id)
        try s.step()
    }

    public func delete(id: Int64) throws {
        let s = try prepare("DELETE FROM entries WHERE id = ?")
        s.bind(1, int: id)
        try s.step()
    }

    /// ピン留めしていない項目を消す。olderThan が nil なら全部。消した画像のファイル名を返す。
    public func deleteUnpinned(olderThan date: Date?) throws -> [String] {
        let condition = date == nil ? "" : " AND last_copied_at < ?"
        let select = try prepare("SELECT image_file FROM entries WHERE pinned_order IS NULL AND image_file IS NOT NULL\(condition)")
        if let date { select.bind(1, double: date.timeIntervalSince1970) }
        var names: [String] = []
        while try select.step() {
            if let name = select.text(0) { names.append(name) }
        }
        let delete = try prepare("DELETE FROM entries WHERE pinned_order IS NULL\(condition)")
        if let date { delete.bind(1, double: date.timeIntervalSince1970) }
        try delete.step()
        return names
    }

    /// テキスト項目を書き換える。同じ内容の別の項目があればそちらを消す。
    public func updateText(id: Int64, text: String, kind: ClipKind, hash: String, at date: Date) throws {
        try exec("BEGIN IMMEDIATE;")
        do {
            let remove = try prepare("DELETE FROM entries WHERE content_hash = ? AND id != ?")
            remove.bind(1, text: hash)
            remove.bind(2, int: id)
            try remove.step()

            let s = try prepare("""
            UPDATE entries SET text = ?, kind = ?, content_hash = ?, rtf = NULL, html = NULL,
                last_copied_at = ? WHERE id = ?
            """)
            s.bind(1, text: text)
            s.bind(2, text: kind.rawValue)
            s.bind(3, text: hash)
            s.bind(4, double: date.timeIntervalSince1970)
            s.bind(5, int: id)
            try s.step()
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    public func setOCR(id: Int64, text: String?) throws {
        let s = try prepare("UPDATE entries SET ocr_text = ?, ocr_done = 1 WHERE id = ?")
        s.bind(1, text: text)
        s.bind(2, int: id)
        try s.step()
    }
}
