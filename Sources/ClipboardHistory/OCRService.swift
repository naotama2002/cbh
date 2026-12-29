import AppKit
import PDFKit
import Vision
import ClipCore

/// 画像と PDF の中の文字を、この Mac の中だけで読み取る（Vision フレームワーク）。
/// 読み取った文字は検索にだけ使い、貼り付けには元の内容を使う。
/// キーボードやマウスを触っていないときに、1件ずつ処理する。
final class OCRService {
    private let store: HistoryStore
    private let queue = DispatchQueue(label: "dev.naotama.clipboard-history.ocr", qos: .utility)
    private var timer: Timer?
    private var busy = false

    static let maxFileBytes = 32 * 1024 * 1024
    static let maxPDFPages = 64

    var isEnabled = false {
        didSet {
            guard isEnabled != oldValue else { return }
            isEnabled ? start() : stop()
        }
    }

    init(store: HistoryStore) {
        self.store = store
    }

    private func start() {
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            self?.tick()
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// 最後にキーボードやマウスを使ってからの秒数。
    private static func idleSeconds() -> Double {
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    private func tick() {
        guard isEnabled, !busy, OCRService.idleSeconds() > 3 else { return }
        guard let entry = store.entriesNeedingOCR(limit: 1).first else { return }
        let urls = PasteActions.ocrURLs(for: entry, store: store)
        if urls.isEmpty {
            // 文字認識の対象ではないファイル。次から飛ばす。
            store.setOCRText(id: entry.id, text: nil)
            return
        }
        busy = true
        queue.async { [weak self] in
            let text = urls.compactMap(OCRService.recognizeText(at:)).joined(separator: "\n")
            DispatchQueue.main.async {
                guard let self else { return }
                self.store.setOCRText(id: entry.id, text: text)
                self.busy = false
            }
        }
    }

    /// すぐに読み取る（⇧⌘T「画像のテキストをコピー」）。
    func recognizeNow(_ entry: ClipEntry, completion: @escaping (String) -> Void) {
        let urls = PasteActions.ocrURLs(for: entry, store: store)
        queue.async {
            let text = urls.compactMap(OCRService.recognizeText(at:)).joined(separator: "\n")
            DispatchQueue.main.async {
                completion(text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }

    static func recognizeText(at url: URL) -> String? {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values?.fileSize, size > maxFileBytes { return nil }

        if url.pathExtension.lowercased() == "pdf" {
            guard let document = PDFDocument(url: url) else { return nil }
            var parts: [String] = []
            for index in 0..<min(document.pageCount, maxPDFPages) {
                guard let page = document.page(at: index) else { continue }
                if let embedded = page.string, !embedded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    parts.append(embedded)
                } else if let image = render(page) {
                    parts.append(recognize(image))
                }
            }
            return parts.joined(separator: "\n")
        }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return recognize(image)
    }

    private static func render(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let size = NSSize(width: bounds.width * 2, height: bounds.height * 2)
        let image = page.thumbnail(of: size, for: .mediaBox)
        var rect = NSRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private static func recognize(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["ja-JP", "en-US"]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }
        let observations = request.results ?? []
        return observations
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }
}
