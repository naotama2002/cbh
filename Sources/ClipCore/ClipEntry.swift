import Foundation
import CryptoKit

/// 履歴に残す項目の種類。1つの項目はどれか1つに決まる。
public enum ClipKind: String, Codable, CaseIterable, Sendable {
    case text
    case image
    case files
    case color
}

/// 上限値。Tinycast のドキュメントに書かれている値に合わせている。
public enum ClipLimits {
    /// これより長いテキストは記録しない（切り詰めずに丸ごと見送る）。
    public static let maxTextLength = 32_000
    /// 1回のコピーで覚えるファイルの数。
    public static let maxFiles = 32
    /// メモリに置いておく新しい項目の数。検索はこれより古い項目も対象。
    public static let inMemoryCount = 1_000
    /// 検索で返す最大件数（種類での絞り込み前）。
    public static let searchResultLimit = 200
    /// この文字数以上で、保存済みの全項目を検索する。
    public static let minIndexedQueryLength = 3
    /// RTF / HTML の付属データとして残す最大サイズ。
    public static let maxRichDataBytes = 2_000_000
    /// 画像として残す最大サイズ（PNG にしたあと）。
    public static let maxImageBytes = 50_000_000
}

/// クリップボードから読み取った、保存前の内容。
public struct ClipCapture: Equatable {
    public var kind: ClipKind
    public var text: String?
    public var rtfData: Data?
    public var htmlData: Data?
    public var imagePNG: Data?
    public var imageWidth: Int?
    public var imageHeight: Int?
    public var filePaths: [String]
    public var sourceBundleID: String?
    public var sourceAppName: String?

    public init(
        kind: ClipKind,
        text: String? = nil,
        rtfData: Data? = nil,
        htmlData: Data? = nil,
        imagePNG: Data? = nil,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        filePaths: [String] = [],
        sourceBundleID: String? = nil,
        sourceAppName: String? = nil
    ) {
        self.kind = kind
        self.text = text
        self.rtfData = rtfData
        self.htmlData = htmlData
        self.imagePNG = imagePNG
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.filePaths = filePaths
        self.sourceBundleID = sourceBundleID
        self.sourceAppName = sourceAppName
    }

    /// テキストのコピー。色の値（#ff0000 など）なら色として扱う。
    /// 長すぎるテキストや空白だけのテキストは nil を返す。
    public static func text(
        _ string: String,
        rtfData: Data? = nil,
        htmlData: Data? = nil,
        sourceBundleID: String? = nil,
        sourceAppName: String? = nil
    ) -> ClipCapture? {
        guard string.count <= ClipLimits.maxTextLength else { return nil }
        guard !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let kind: ClipKind = ContentClassifier.isColor(string) ? .color : .text
        return ClipCapture(
            kind: kind,
            text: string,
            rtfData: rtfData.flatMap { $0.count <= ClipLimits.maxRichDataBytes ? $0 : nil },
            htmlData: htmlData.flatMap { $0.count <= ClipLimits.maxRichDataBytes ? $0 : nil },
            sourceBundleID: sourceBundleID,
            sourceAppName: sourceAppName
        )
    }

    /// 同じ内容かどうかを見分けるためのハッシュ。同じ内容をもう一度コピーすると先頭に移る。
    public var contentHash: String {
        switch kind {
        case .text, .color:
            return ClipCapture.hash(kind: kind, payload: Data((text ?? "").utf8))
        case .image:
            return ClipCapture.hash(kind: kind, payload: imagePNG ?? Data())
        case .files:
            return ClipCapture.hash(kind: kind, payload: Data(filePaths.joined(separator: "\n").utf8))
        }
    }

    public static func hash(kind: ClipKind, payload: Data) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(kind.rawValue.utf8))
        hasher.update(data: Data([0]))
        hasher.update(data: payload)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func hash(kind: ClipKind, text: String) -> String {
        hash(kind: kind, payload: Data(text.utf8))
    }
}

/// 保存済みの履歴の1項目。
public struct ClipEntry: Identifiable, Equatable, Hashable {
    public var id: Int64
    public var kind: ClipKind
    public var text: String?
    public var rtfData: Data?
    public var htmlData: Data?
    /// 画像の保存ファイル名（images フォルダの中）。
    public var imageFileName: String?
    public var imageWidth: Int?
    public var imageHeight: Int?
    public var filePaths: [String]
    public var sourceBundleID: String?
    public var sourceAppName: String?
    public var createdAt: Date
    public var lastCopiedAt: Date
    /// ピン留めの順番。nil ならピン留めなし。
    public var pinnedOrder: Int?
    public var contentHash: String
    /// 文字認識で読み取ったテキスト（検索にだけ使う）。
    public var ocrText: String?

    public init(
        id: Int64,
        kind: ClipKind,
        text: String? = nil,
        rtfData: Data? = nil,
        htmlData: Data? = nil,
        imageFileName: String? = nil,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        filePaths: [String] = [],
        sourceBundleID: String? = nil,
        sourceAppName: String? = nil,
        createdAt: Date,
        lastCopiedAt: Date,
        pinnedOrder: Int? = nil,
        contentHash: String,
        ocrText: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.rtfData = rtfData
        self.htmlData = htmlData
        self.imageFileName = imageFileName
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.filePaths = filePaths
        self.sourceBundleID = sourceBundleID
        self.sourceAppName = sourceAppName
        self.createdAt = createdAt
        self.lastCopiedAt = lastCopiedAt
        self.pinnedOrder = pinnedOrder
        self.contentHash = contentHash
        self.ocrText = ocrText
    }

    public var isPinned: Bool { pinnedOrder != nil }
    public var hasRichText: Bool { rtfData != nil || htmlData != nil }

    /// 一覧に出す1行の見出し。
    public var title: String {
        switch kind {
        case .text, .color:
            let source = text ?? ""
            let line = source
                .split(whereSeparator: { $0.isNewline })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first(where: { !$0.isEmpty }) ?? source.trimmingCharacters(in: .whitespacesAndNewlines)
            return String(line.prefix(200))
        case .image:
            if let w = imageWidth, let h = imageHeight {
                return "画像 \(w)×\(h)"
            }
            return "画像"
        case .files:
            guard let first = filePaths.first else { return "ファイル" }
            let name = (first as NSString).lastPathComponent
            return filePaths.count > 1 ? "\(name) ほか \(filePaths.count - 1) 件" : name
        }
    }

    /// プレーンテキストとして貼り付けるときの文字列。画像は nil。
    public var plainTextForPaste: String? {
        switch kind {
        case .text, .color: return text
        case .files: return filePaths.joined(separator: "\n")
        case .image: return nil
        }
    }

    /// テキスト項目の分類（リンク・メールアドレス・ふつうのテキスト）。
    public var textCategory: TextCategory? {
        guard kind == .text, let text else { return nil }
        return ContentClassifier.category(of: text)
    }
}
