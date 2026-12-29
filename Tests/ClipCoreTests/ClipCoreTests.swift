import XCTest
@testable import ClipCore

final class ContentClassifierTests: XCTestCase {
    func testHexColors() {
        XCTAssertEqual(ContentClassifier.parseColor("#ff0000"), RGBAColor(red: 1, green: 0, blue: 0))
        XCTAssertEqual(ContentClassifier.parseColor("#0f0"), RGBAColor(red: 0, green: 1, blue: 0))
        XCTAssertNotNil(ContentClassifier.parseColor("  #336699cc \n"))
        XCTAssertNil(ContentClassifier.parseColor("#12345"))
        XCTAssertNil(ContentClassifier.parseColor("ff0000"))
    }

    func testFunctionalColors() {
        XCTAssertEqual(ContentClassifier.parseColor("rgb(255, 0, 0)"), RGBAColor(red: 1, green: 0, blue: 0))
        XCTAssertEqual(ContentClassifier.parseColor("rgba(0 0 255 / 50%)")?.alpha, 0.5)
        let hsl = ContentClassifier.parseColor("hsl(120, 100%, 50%)")
        XCTAssertEqual(hsl?.green ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(hsl?.red ?? 1, 0, accuracy: 0.001)
        let white = ContentClassifier.parseColor("oklch(100% 0 0)")
        XCTAssertEqual(white?.red ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(white?.blue ?? 0, 1, accuracy: 0.01)
        XCTAssertNotNil(ContentClassifier.parseColor("oklch(0.7 0.15 250)"))
        XCTAssertNil(ContentClassifier.parseColor("rgb(1, 2)"))
        XCTAssertNil(ContentClassifier.parseColor("hello rgb(1,2,3)"))
    }

    func testTextCategories() {
        XCTAssertEqual(ContentClassifier.category(of: "https://example.com/a?b=1"), .link)
        XCTAssertEqual(ContentClassifier.category(of: "example.com"), .link)
        XCTAssertEqual(ContentClassifier.category(of: "naotama@example.jp"), .email)
        XCTAssertEqual(ContentClassifier.category(of: "Safari.app"), .plain)
        XCTAssertEqual(ContentClassifier.category(of: "report.pdf"), .plain)
        XCTAssertEqual(ContentClassifier.category(of: "index.html"), .plain)
        XCTAssertEqual(ContentClassifier.category(of: "see https://example.com"), .plain)
        XCTAssertEqual(ContentClassifier.category(of: String(repeating: "a", count: 3000) + ".com"), .plain)
    }

    func testFilters() {
        let now = Date()
        func make(_ kind: ClipKind, _ text: String?) -> ClipEntry {
            ClipEntry(id: 1, kind: kind, text: text, createdAt: now, lastCopiedAt: now, contentHash: "x")
        }
        XCTAssertTrue(ClipFilter.links.matches(make(.text, "https://a.dev")))
        XCTAssertFalse(ClipFilter.text.matches(make(.text, "https://a.dev")))
        XCTAssertTrue(ClipFilter.text.matches(make(.text, "こんにちは 世界")))
        XCTAssertTrue(ClipFilter.emails.matches(make(.text, "a@b.co")))
        XCTAssertTrue(ClipFilter.colors.matches(make(.color, "#fff")))
        XCTAssertTrue(ClipFilter.all.matches(make(.image, nil)))
    }
}

final class CaptureTests: XCTestCase {
    func testTextCaptureRules() {
        XCTAssertEqual(ClipCapture.text("#abcdef")?.kind, .color)
        XCTAssertEqual(ClipCapture.text("hello")?.kind, .text)
        XCTAssertNil(ClipCapture.text("   \n "))
        XCTAssertNil(ClipCapture.text(String(repeating: "a", count: ClipLimits.maxTextLength + 1)))
        XCTAssertNotNil(ClipCapture.text(String(repeating: "a", count: ClipLimits.maxTextLength)))
    }

    func testTitle() {
        let now = Date()
        let e = ClipEntry(id: 1, kind: .text, text: "\n\n  一行目  \n二行目", createdAt: now, lastCopiedAt: now, contentHash: "x")
        XCTAssertEqual(e.title, "一行目")
        let f = ClipEntry(id: 2, kind: .files, filePaths: ["/a/b.txt", "/a/c.txt"], createdAt: now, lastCopiedAt: now, contentHash: "y")
        XCTAssertEqual(f.title, "b.txt ほか 1 件")
        XCTAssertEqual(f.plainTextForPaste, "/a/b.txt\n/a/c.txt")
    }
}

final class SettingsTests: XCTestCase {
    func testDefaultsWhenMissing() throws {
        let decoded = try JSONDecoder().decode(ClipSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(decoded, ClipSettings())
        XCTAssertEqual(decoded.historyShortcut, .defaultHistory)
        XCTAssertEqual(decoded.retention, .threeMonths)
        XCTAssertEqual(decoded.defaultAction, .paste)
    }

    func testClearedShortcutSurvivesRoundTrip() throws {
        var s = ClipSettings()
        s.historyShortcut = nil
        s.pasteSequentiallyShortcut = KeyShortcut(keyCode: 9, carbonModifiers: KeyShortcut.controlFlag | KeyShortcut.optionFlag, key: "V")
        let data = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(ClipSettings.self, from: data)
        XCTAssertNil(back.historyShortcut)
        XCTAssertEqual(back.pasteSequentiallyShortcut?.displayString, "⌃⌥V")
    }

    func testShortcutDisplay() {
        XCTAssertEqual(KeyShortcut.defaultHistory.displayString, "⇧⌘V")
    }
}

final class PasteSequencerTests: XCTestCase {
    func testSequenceAndReset() {
        let now = Date()
        let entries = (1...3).map {
            ClipEntry(id: Int64($0), kind: .text, text: "\($0)", createdAt: now, lastCopiedAt: now, contentHash: "\($0)")
        }
        let seq = PasteSequencer(resetAfter: 60)
        XCTAssertEqual(seq.next(from: entries, now: now), .entry(entries[0]))
        XCTAssertEqual(seq.next(from: entries, now: now), .entry(entries[1]))
        seq.retryLast()
        XCTAssertEqual(seq.next(from: entries, now: now), .entry(entries[1]))
        XCTAssertEqual(seq.next(from: entries, now: now), .entry(entries[2]))
        XCTAssertEqual(seq.next(from: entries, now: now), .exhausted)
        // 1分以上あくと最新に戻る。
        XCTAssertEqual(seq.next(from: entries, now: now.addingTimeInterval(61)), .entry(entries[0]))
        seq.reset()
        XCTAssertEqual(seq.next(from: entries, now: now), .entry(entries[0]))
    }
}

final class HistoryStoreTests: XCTestCase {
    var dir: URL!
    var store: HistoryStore!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try HistoryStore(directory: dir)
    }

    override func tearDownWithError() throws {
        store = nil
        try? FileManager.default.removeItem(at: dir)
    }

    private func addText(_ s: String, at date: Date = Date()) -> ClipEntry? {
        store.add(ClipCapture.text(s, sourceAppName: "TextEdit")!, now: date)
    }

    func testAddAndDedupe() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let a = addText("alpha", at: t0)
        _ = addText("beta", at: t0.addingTimeInterval(1))
        XCTAssertEqual(store.recent.map(\.text), ["beta", "alpha"])
        let again = addText("alpha", at: t0.addingTimeInterval(2))
        XCTAssertEqual(again?.id, a?.id)
        XCTAssertEqual(store.recent.map(\.text), ["alpha", "beta"])
        XCTAssertEqual(store.totalCount(), 2)
    }

    func testPinningAndClear() throws {
        let a = try XCTUnwrap(addText("keep me"))
        _ = addText("temp")
        store.togglePin(id: a.id)
        XCTAssertEqual(store.pinned.map(\.id), [a.id])
        XCTAssertEqual(store.recent.map(\.text), ["temp"])
        store.deleteAllUnpinned()
        XCTAssertTrue(store.recent.isEmpty)
        XCTAssertEqual(store.pinned.count, 1)
        store.togglePin(id: a.id)
        XCTAssertEqual(store.recent.first?.id, a.id)
        XCTAssertTrue(store.pinned.isEmpty)
    }

    func testPinnedNotMovedByBump() throws {
        let a = try XCTUnwrap(addText("one", at: Date(timeIntervalSince1970: 10)))
        store.togglePin(id: a.id)
        let before = store.entry(id: a.id)?.lastCopiedAt
        store.bump(id: a.id, now: Date(timeIntervalSince1970: 99))
        XCTAssertEqual(store.entry(id: a.id)?.lastCopiedAt, before)
    }

    func testRetentionKeepsPinned() throws {
        let now = Date()
        let old = try XCTUnwrap(addText("old", at: now.addingTimeInterval(-86_400 * 10)))
        let oldPinned = try XCTUnwrap(addText("old pinned", at: now.addingTimeInterval(-86_400 * 10)))
        store.togglePin(id: oldPinned.id)
        _ = addText("new", at: now)
        store.applyRetention(.oneWeek, now: now)
        XCTAssertNil(store.entry(id: old.id))
        XCTAssertNotNil(store.entry(id: oldPinned.id))
        XCTAssertEqual(store.recent.map(\.text), ["new"])
    }

    func testSearchShortAndLong() {
        _ = addText("東京タワーの写真")
        _ = addText("Kyoto station")
        _ = addText("#ff8800")
        XCTAssertEqual(store.query("東京", filter: .all).map(\.text), ["東京タワーの写真"])
        XCTAssertEqual(store.query("kyoto STATION", filter: .all).map(\.text), ["Kyoto station"])
        XCTAssertEqual(store.query("", filter: .colors).map(\.text), ["#ff8800"])
        XCTAssertEqual(store.query("textedit", filter: .all).count, 3)
        XCTAssertTrue(store.query("50%_", filter: .all).isEmpty)
    }

    func testEditMergesDuplicates() throws {
        let a = try XCTUnwrap(addText("first"))
        _ = try XCTUnwrap(addText("second"))
        let edited = store.updateText(id: a.id, text: "second")
        XCTAssertEqual(edited?.id, a.id)
        XCTAssertEqual(store.totalCount(), 1)
        XCTAssertEqual(store.updateText(id: a.id, text: "#000")?.kind, .color)
    }

    func testImagesAreStoredAndRemoved() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let capture = ClipCapture(kind: .image, imagePNG: png, imageWidth: 10, imageHeight: 20)
        let e = try XCTUnwrap(store.add(capture))
        let url = try XCTUnwrap(store.imageURL(for: e))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(e.title, "画像 10×20")
        store.delete(id: e.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testFilesAndOCR() throws {
        let capture = ClipCapture(kind: .files, filePaths: ["/Users/me/請求書.pdf"])
        let e = try XCTUnwrap(store.add(capture))
        XCTAssertEqual(store.entriesNeedingOCR(limit: 5).map(\.id), [e.id])
        store.setOCRText(id: e.id, text: "合計 12,000 円")
        XCTAssertTrue(store.entriesNeedingOCR(limit: 5).isEmpty)
        XCTAssertEqual(store.query("12,000", filter: .files).map(\.id), [e.id])
        XCTAssertEqual(store.query("請求書", filter: .all).map(\.id), [e.id])
    }
}

final class HTMLTextTests: XCTestCase {
    func testStripsTagsAndDecodes() {
        let html = """
        <html><head><style>p{color:red}</style></head><body>
        <p>こんにちは&nbsp;<b>世界</b></p><img src="https://example.com/x.png">
        <ul><li>A &amp; B</li><li>&#x3042;&#12354;</li></ul><script>alert(1)</script>
        </body></html>
        """
        XCTAssertEqual(HTMLText.plainText(from: html), "こんにちは 世界\n\nA & B\nああ")
    }
}
