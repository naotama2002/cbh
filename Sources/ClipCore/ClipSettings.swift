import Foundation

/// 履歴を残す期間。ピン留めした項目は期間を過ぎても消えない。
public enum RetentionPeriod: String, Codable, CaseIterable, Sendable {
    case oneDay
    case oneWeek
    case oneMonth
    case threeMonths
    case sixMonths
    case oneYear
    case forever

    public var label: String {
        switch self {
        case .oneDay: return "1日"
        case .oneWeek: return "1週間"
        case .oneMonth: return "1か月"
        case .threeMonths: return "3か月"
        case .sixMonths: return "6か月"
        case .oneYear: return "1年"
        case .forever: return "ずっと"
        }
    }

    /// 秒数。forever は nil。
    public var interval: TimeInterval? {
        let day: TimeInterval = 86_400
        switch self {
        case .oneDay: return day
        case .oneWeek: return day * 7
        case .oneMonth: return day * 30
        case .threeMonths: return day * 90
        case .sixMonths: return day * 182
        case .oneYear: return day * 365
        case .forever: return nil
        }
    }
}

/// ↩ キーで行う操作。⌘↩ には残りの「貼り付け」か「コピー」が割り当たる。
public enum DefaultAction: String, Codable, CaseIterable, Sendable {
    case paste
    case copy
    case pastePlainText

    public var label: String {
        switch self {
        case .paste: return "貼り付け"
        case .copy: return "クリップボードにコピー"
        case .pastePlainText: return "プレーンテキストで貼り付け"
        }
    }
}

/// グローバルショートカット。修飾キーは Carbon の値で持つ（Carbon を読み込まずに済むよう数値で定義）。
public struct KeyShortcut: Codable, Equatable, Hashable, Sendable {
    public static let commandFlag: UInt32 = 0x0100
    public static let shiftFlag: UInt32 = 0x0200
    public static let optionFlag: UInt32 = 0x0800
    public static let controlFlag: UInt32 = 0x1000

    public var keyCode: UInt32
    public var carbonModifiers: UInt32
    /// 画面に出すキー名（"V" など）。
    public var key: String

    public init(keyCode: UInt32, carbonModifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.key = key
    }

    public var displayString: String {
        var s = ""
        if carbonModifiers & KeyShortcut.controlFlag != 0 { s += "⌃" }
        if carbonModifiers & KeyShortcut.optionFlag != 0 { s += "⌥" }
        if carbonModifiers & KeyShortcut.shiftFlag != 0 { s += "⇧" }
        if carbonModifiers & KeyShortcut.commandFlag != 0 { s += "⌘" }
        return s + key
    }

    /// 履歴を開く既定のショートカット（⇧⌘V）。V のキーコードは 9。
    public static let defaultHistory = KeyShortcut(
        keyCode: 9,
        carbonModifiers: commandFlag | shiftFlag,
        key: "V"
    )
}

/// 記録しないアプリ。
public struct ExcludedApp: Codable, Hashable, Identifiable, Sendable {
    public var bundleID: String
    public var name: String
    public var id: String { bundleID }

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// 設定。保存されていない項目は既定値になる。
public struct ClipSettings: Codable, Equatable, Sendable {
    public static let storageKey = "ClipboardHistory.settings.v1"

    /// Tinycast の既定（キーチェーンアクセス、パスワード）に、よく使われるパスワード管理アプリを足している。
    public static let defaultExcludedApps: [ExcludedApp] = [
        ExcludedApp(bundleID: "com.apple.keychainaccess", name: "キーチェーンアクセス"),
        ExcludedApp(bundleID: "com.apple.Passwords", name: "パスワード"),
        ExcludedApp(bundleID: "com.1password.1password", name: "1Password"),
        ExcludedApp(bundleID: "com.agilebits.onepassword7", name: "1Password 7"),
        ExcludedApp(bundleID: "com.bitwarden.desktop", name: "Bitwarden"),
    ]

    public var historyEnabled: Bool = true
    public var historyShortcut: KeyShortcut? = .defaultHistory
    public var pasteSequentiallyShortcut: KeyShortcut? = nil
    public var retention: RetentionPeriod = .threeMonths
    public var ocrEnabled: Bool = false
    public var defaultAction: DefaultAction = .paste
    public var excludedApps: [ExcludedApp] = ClipSettings.defaultExcludedApps
    /// 秘密情報（API トークンなど）らしいコピーの扱い。検出の規則は secretlint を移植したもの。
    public var secretHandling: SecretHandling = .skip

    public init() {}

    enum CodingKeys: String, CodingKey {
        case historyEnabled, historyShortcut, pasteSequentiallyShortcut, retention
        case ocrEnabled, defaultAction, excludedApps, secretHandling
    }

    public init(from decoder: Decoder) throws {
        let defaults = ClipSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        historyEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .historyEnabled)) ?? defaults.historyEnabled
        // ショートカットは「なし」にした状態（null）を既定値と区別する。
        if c.contains(.historyShortcut) {
            historyShortcut = try? c.decodeIfPresent(KeyShortcut.self, forKey: .historyShortcut)
        } else {
            historyShortcut = defaults.historyShortcut
        }
        if c.contains(.pasteSequentiallyShortcut) {
            pasteSequentiallyShortcut = try? c.decodeIfPresent(KeyShortcut.self, forKey: .pasteSequentiallyShortcut)
        } else {
            pasteSequentiallyShortcut = defaults.pasteSequentiallyShortcut
        }
        retention = (try? c.decodeIfPresent(RetentionPeriod.self, forKey: .retention)) ?? defaults.retention
        ocrEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .ocrEnabled)) ?? defaults.ocrEnabled
        defaultAction = (try? c.decodeIfPresent(DefaultAction.self, forKey: .defaultAction)) ?? defaults.defaultAction
        excludedApps = (try? c.decodeIfPresent([ExcludedApp].self, forKey: .excludedApps)) ?? defaults.excludedApps
        secretHandling = (try? c.decodeIfPresent(SecretHandling.self, forKey: .secretHandling)) ?? defaults.secretHandling
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(historyEnabled, forKey: .historyEnabled)
        try c.encode(historyShortcut, forKey: .historyShortcut)
        try c.encode(pasteSequentiallyShortcut, forKey: .pasteSequentiallyShortcut)
        try c.encode(retention, forKey: .retention)
        try c.encode(ocrEnabled, forKey: .ocrEnabled)
        try c.encode(defaultAction, forKey: .defaultAction)
        try c.encode(excludedApps, forKey: .excludedApps)
        try c.encode(secretHandling, forKey: .secretHandling)
    }

    public static func load(from defaults: UserDefaults) -> ClipSettings {
        guard let data = defaults.data(forKey: storageKey),
              let settings = try? JSONDecoder().decode(ClipSettings.self, from: data) else {
            return ClipSettings()
        }
        return settings
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: ClipSettings.storageKey)
        }
    }

    public var excludedBundleIDs: Set<String> {
        Set(excludedApps.map(\.bundleID))
    }
}

/// 「順番に貼り付け」の位置を覚える。新しくコピーしたときか、約1分たつと最新に戻る。
public final class PasteSequencer {
    public enum Step: Equatable {
        case entry(ClipEntry)
        case exhausted
    }

    public let resetAfter: TimeInterval
    private var nextIndex = 0
    private var lastUsed: Date?

    public init(resetAfter: TimeInterval = 60) {
        self.resetAfter = resetAfter
    }

    public func reset() {
        nextIndex = 0
        lastUsed = nil
    }

    /// entries は新しい順。
    public func next(from entries: [ClipEntry], now: Date = Date()) -> Step {
        if let lastUsed, now.timeIntervalSince(lastUsed) > resetAfter {
            nextIndex = 0
        }
        lastUsed = now
        guard nextIndex < entries.count else { return .exhausted }
        let entry = entries[nextIndex]
        nextIndex += 1
        return .entry(entry)
    }

    /// 貼り付けのキー操作を送れなかったとき、次の押下で同じ項目をもう一度試す。
    public func retryLast() {
        if nextIndex > 0 { nextIndex -= 1 }
    }
}
