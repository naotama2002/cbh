import Foundation

/// テキストの分類。リンクとメールアドレスは保存せず、検索のときに判定する。
public enum TextCategory: Equatable, Sendable {
    case plain
    case link
    case email
}

/// 0〜1 の RGBA。
public struct RGBAColor: Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

/// コピーされたテキストの中身を見分ける。
public enum ContentClassifier {
    // MARK: - 色

    private static let hexRegex = try! NSRegularExpression(
        pattern: "^#([0-9a-fA-F]{3}|[0-9a-fA-F]{4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$"
    )
    private static let functionRegex = try! NSRegularExpression(
        pattern: "^(rgba?|hsla?|oklch)\\(([^()]*)\\)$",
        options: [.caseInsensitive]
    )

    /// #RGB、rgb()、hsl()、oklch() のどれかなら true。
    public static func isColor(_ text: String) -> Bool {
        parseColor(text) != nil
    }

    public static func parseColor(_ raw: String) -> RGBAColor? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 80 else { return nil }
        let range = NSRange(text.startIndex..., in: text)

        if let match = hexRegex.firstMatch(in: text, range: range),
           let hexRange = Range(match.range(at: 1), in: text) {
            return parseHex(String(text[hexRange]))
        }

        guard let match = functionRegex.firstMatch(in: text, range: range),
              let nameRange = Range(match.range(at: 1), in: text),
              let argsRange = Range(match.range(at: 2), in: text) else {
            return nil
        }
        let name = text[nameRange].lowercased()
        let tokens = text[argsRange]
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: "/", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .map { String($0).lowercased() }

        switch name {
        case "rgb", "rgba": return parseRGB(tokens)
        case "hsl", "hsla": return parseHSL(tokens)
        case "oklch": return parseOKLCH(tokens)
        default: return nil
        }
    }

    private static func parseHex(_ hex: String) -> RGBAColor? {
        var chars = Array(hex)
        if chars.count == 3 || chars.count == 4 {
            chars = chars.flatMap { [$0, $0] }
        }
        guard chars.count == 6 || chars.count == 8, let value = UInt64(String(chars), radix: 16) else {
            return nil
        }
        if chars.count == 6 {
            return RGBAColor(
                red: Double((value >> 16) & 0xff) / 255,
                green: Double((value >> 8) & 0xff) / 255,
                blue: Double(value & 0xff) / 255
            )
        }
        return RGBAColor(
            red: Double((value >> 24) & 0xff) / 255,
            green: Double((value >> 16) & 0xff) / 255,
            blue: Double((value >> 8) & 0xff) / 255,
            alpha: Double(value & 0xff) / 255
        )
    }

    /// "50%" → (50, true)、"0.5" → (0.5, false)
    private static func number(_ token: String) -> (value: Double, percent: Bool)? {
        if token.hasSuffix("%") {
            guard let v = Double(token.dropLast()) else { return nil }
            return (v, true)
        }
        guard let v = Double(token) else { return nil }
        return (v, false)
    }

    private static func alpha(_ token: String?) -> Double? {
        guard let token else { return 1 }
        guard let n = number(token) else { return nil }
        return clamp(n.percent ? n.value / 100 : n.value)
    }

    /// 色相。単位なしは度。deg / turn / rad / grad に対応。
    private static func hue(_ token: String) -> Double? {
        let units: [(String, Double)] = [("deg", 1), ("grad", 0.9), ("rad", 180 / .pi), ("turn", 360)]
        for (suffix, factor) in units where token.hasSuffix(suffix) {
            guard let v = Double(token.dropLast(suffix.count)) else { return nil }
            return v * factor
        }
        return Double(token)
    }

    private static func parseRGB(_ tokens: [String]) -> RGBAColor? {
        guard tokens.count == 3 || tokens.count == 4 else { return nil }
        var channels: [Double] = []
        for token in tokens.prefix(3) {
            guard let n = number(token) else { return nil }
            channels.append(clamp(n.percent ? n.value / 100 : n.value / 255))
        }
        guard let a = alpha(tokens.count == 4 ? tokens[3] : nil) else { return nil }
        return RGBAColor(red: channels[0], green: channels[1], blue: channels[2], alpha: a)
    }

    private static func parseHSL(_ tokens: [String]) -> RGBAColor? {
        guard tokens.count == 3 || tokens.count == 4,
              let h = hue(tokens[0]),
              let s = number(tokens[1]),
              let l = number(tokens[2]),
              let a = alpha(tokens.count == 4 ? tokens[3] : nil) else {
            return nil
        }
        let sat = clamp(s.value / 100)
        let light = clamp(l.value / 100)
        let hh = ((h.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360) / 360

        func channel(_ n: Double) -> Double {
            let k = (n + hh * 12).truncatingRemainder(dividingBy: 12)
            let amount = sat * min(light, 1 - light)
            return light - amount * max(-1, min(k - 3, 9 - k, 1))
        }
        return RGBAColor(red: channel(0), green: channel(8), blue: channel(4), alpha: a)
    }

    private static func parseOKLCH(_ tokens: [String]) -> RGBAColor? {
        guard tokens.count == 3 || tokens.count == 4,
              let l = number(tokens[0]),
              let c = number(tokens[1]),
              let h = hue(tokens[2]),
              let a = alpha(tokens.count == 4 ? tokens[3] : nil) else {
            return nil
        }
        let lightness = l.percent ? l.value / 100 : l.value
        let chroma = c.percent ? c.value / 100 * 0.4 : c.value
        let radians = h * .pi / 180
        let labA = chroma * cos(radians)
        let labB = chroma * sin(radians)

        let l_ = lightness + 0.3963377774 * labA + 0.2158037573 * labB
        let m_ = lightness - 0.1055613458 * labA - 0.0638541728 * labB
        let s_ = lightness - 0.0894841775 * labA - 1.2914855480 * labB
        let lc = l_ * l_ * l_
        let mc = m_ * m_ * m_
        let sc = s_ * s_ * s_

        let r = 4.0767416621 * lc - 3.3077115913 * mc + 0.2309699292 * sc
        let g = -1.2684380046 * lc + 2.6097574011 * mc - 0.3413193965 * sc
        let b = -0.0041960863 * lc - 0.7034186147 * mc + 1.7076147010 * sc

        func gamma(_ x: Double) -> Double {
            x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
        }
        return RGBAColor(red: clamp(gamma(r)), green: clamp(gamma(g)), blue: clamp(gamma(b)), alpha: a)
    }

    private static func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }

    // MARK: - リンクとメールアドレス

    private static let emailRegex = try! NSRegularExpression(
        pattern: "^[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}$",
        options: [.caseInsensitive]
    )

    /// スキームのないドメイン。小文字で、よくある末尾のものだけ。
    /// Safari.app、report.pdf、index.html はテキストのまま。
    private static let bareDomainRegex = try! NSRegularExpression(
        pattern: "^(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\\.)+(?:com|net|org|io|dev|jp|co|ai|me|info|edu|gov|us|uk|de|fr|tv|xyz|so|gg|sh|cc|ly|to)(?::[0-9]+)?(?:/\\S*)?$"
    )

    /// 2,048 バイトを超えるテキストや、空白を含むテキストはふつうのテキスト。
    public static func category(of text: String) -> TextCategory {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.utf8.count > 2_048 {
            return .plain
        }
        if trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
            return .plain
        }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        if emailRegex.firstMatch(in: trimmed, range: range) != nil {
            return .email
        }
        if let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           ["http", "https", "ftp"].contains(scheme),
           url.host != nil {
            return .link
        }
        if bareDomainRegex.firstMatch(in: trimmed, range: range) != nil {
            return .link
        }
        return .plain
    }
}

/// 一覧の種類での絞り込み（⌘P）。1つの項目はどれか1つの種類に入る。
public enum ClipFilter: String, CaseIterable, Sendable {
    case all
    case text
    case images
    case files
    case colors
    case links
    case emails

    public var label: String {
        switch self {
        case .all: return "すべての種類"
        case .text: return "テキストのみ"
        case .images: return "画像のみ"
        case .files: return "ファイルのみ"
        case .colors: return "色のみ"
        case .links: return "リンクのみ"
        case .emails: return "メールアドレスのみ"
        }
    }

    public var emptyMessage: String {
        switch self {
        case .all: return "まだ履歴がありません。何かをコピーするとここに出ます。"
        case .text: return "テキストの履歴はありません。"
        case .images: return "画像の履歴はありません。"
        case .files: return "ファイルの履歴はありません。"
        case .colors: return "色の履歴はありません。"
        case .links: return "リンクの履歴はありません。"
        case .emails: return "メールアドレスの履歴はありません。"
        }
    }

    public func matches(_ entry: ClipEntry) -> Bool {
        switch self {
        case .all: return true
        case .text: return entry.kind == .text && entry.textCategory == .plain
        case .images: return entry.kind == .image
        case .files: return entry.kind == .files
        case .colors: return entry.kind == .color
        case .links: return entry.kind == .text && entry.textCategory == .link
        case .emails: return entry.kind == .text && entry.textCategory == .email
        }
    }
}
