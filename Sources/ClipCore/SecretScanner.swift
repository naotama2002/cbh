import Foundation

// 秘密情報（API トークン、秘密鍵、接続文字列のパスワードなど）を見つける。
//
// 検出の規則は azu さんの secretlint（https://github.com/secretlint/secretlint, MIT License）の
// おすすめ規則（@secretlint/secretlint-rule-preset-recommend）を Swift に書き直したもの。
// 規則の中身・除外する値・チェックサムの確かめ方は secretlint のソースに合わせている。
// 移植元: secretlint の packages/@secretlint/core/src/builtin/rules/*（2026-12-30 時点の main）
// ライセンス本文は THIRD_PARTY_NOTICES.md を参照。
//
// secretlint の JavaScript の正規表現と、NSRegularExpression（ICU）の違いへの対応:
// - JavaScript の \b・\w・\d は ASCII だけを対象にするため、ASCII の文字クラスに書き換えている。

/// 見つかった秘密情報。
public struct SecretFinding: Equatable, Sendable {
    /// secretlint の規則名（"github" など）。
    public let ruleID: String
    /// 画面に出す名前（"GitHub のトークン" など）。
    public let label: String
    /// 文字列の中の位置（UTF-16 単位）。
    public let range: NSRange
    /// 見つかった値そのもの。表示やログには出さないこと。
    public let text: String
}

/// コピーした内容に秘密情報が含まれていたときの扱い。
public enum SecretHandling: String, Codable, CaseIterable, Sendable {
    /// 履歴に残さない（既定）。
    case skip
    /// 見つかった部分を *** に置き換えて残す。
    case mask
    /// 調べない。
    case off

    public var label: String {
        switch self {
        case .skip: return "履歴に残さない"
        case .mask: return "伏せ字（***）にして残す"
        case .off: return "調べない"
        }
    }
}

public enum SecretScanner {
    /// 秘密情報を探す。
    /// - Parameter fileName: secretlint はファイル名で規則の当てはめ方を変える（npm と GCP）。
    ///   クリップボードには名前がないので nil。nil のときは、より多く見つける側に倒している。
    public static func scan(_ text: String, fileName: String? = nil) -> [SecretFinding] {
        guard !text.isEmpty else { return [] }
        let ns = text as NSString
        let lowered = text.lowercased()
        var findings: [SecretFinding] = []

        // 行ごとの範囲（secretlint と同じく、行末の改行を含む）
        var lines: [NSRange] = []
        var start = 0
        while start < ns.length {
            let newline = ns.range(of: "\n", options: [], range: NSRange(location: start, length: ns.length - start))
            let end = newline.location == NSNotFound ? ns.length : newline.location + 1
            lines.append(NSRange(location: start, length: end - start))
            start = end
        }

        for pattern in SecretRules.patterns {
            // キーワードを1つも含まないなら、その規則は当てはまらない（どの検出にもキーワードが含まれる）。
            if !pattern.keywords.isEmpty && !pattern.keywords.contains(where: { lowered.contains($0) }) {
                continue
            }
            let ranges: [NSRange]
            switch pattern.scope {
            case .file:
                ranges = [NSRange(location: 0, length: ns.length)]
            case .line:
                ranges = pattern.keywords.isEmpty ? lines : lines.filter { line in
                    let lineText = ns.substring(with: line).lowercased()
                    return pattern.keywords.contains { lineText.contains($0) }
                }
            }
            for searchRange in ranges {
                for result in pattern.regex.matches(in: text, options: [], range: searchRange) {
                    let match = PatternMatch(result: result, source: ns, groupNames: pattern.groupNames)
                    // 「xxxxxxxx…」「0123456789…」のような見本の値は飛ばす（secretlint の isDummyValue）。
                    if DummyValue.isDummy(match.group("secret") ?? match.text) {
                        continue
                    }
                    if let validate = pattern.validate, !validate(match, fileName) {
                        continue
                    }
                    var range = result.range
                    if let groupName = pattern.reportGroup, let groupRange = match.range(of: groupName) {
                        range = groupRange
                    }
                    findings.append(SecretFinding(
                        ruleID: pattern.ruleID,
                        label: pattern.label,
                        range: range,
                        text: ns.substring(with: range)
                    ))
                }
            }
        }

        if let gcp = GCPServiceAccount.find(in: text, fileName: fileName) {
            findings.append(gcp)
        }
        return findings
    }

    /// 見つかった部分を *** に置き換えた文字列。
    public static func masked(_ text: String, findings: [SecretFinding]) -> String {
        let ns = NSMutableString(string: text)
        // 重なりをまとめてから、後ろから置き換える。
        let sorted = findings.map(\.range).sorted { $0.location < $1.location }
        var merged: [NSRange] = []
        for range in sorted {
            if let last = merged.last, range.location <= NSMaxRange(last) {
                merged[merged.count - 1] = NSUnionRange(last, range)
            } else {
                merged.append(range)
            }
        }
        for range in merged.reversed() {
            ns.replaceCharacters(in: range, with: "***")
        }
        return ns as String
    }
}

// MARK: - 規則の部品

struct PatternMatch {
    let result: NSTextCheckingResult
    let source: NSString
    let groupNames: [String]

    init(result: NSTextCheckingResult, source: NSString, groupNames: [String]) {
        self.result = result
        self.source = source
        self.groupNames = groupNames
    }

    var text: String { source.substring(with: result.range) }

    /// 番号のグループ（1 始まり）。
    func capture(_ index: Int) -> String? {
        guard index < result.numberOfRanges else { return nil }
        let r = result.range(at: index)
        return r.location == NSNotFound ? nil : source.substring(with: r)
    }

    func range(of name: String) -> NSRange? {
        guard groupNames.contains(name) else { return nil }
        let r = result.range(withName: name)
        return r.location == NSNotFound ? nil : r
    }

    func group(_ name: String) -> String? {
        range(of: name).map { source.substring(with: $0) }
    }
}

struct SecretPattern {
    enum Scope {
        case line
        case file
    }

    let ruleID: String
    let label: String
    let regex: NSRegularExpression
    let groupNames: [String]
    /// 小文字にしたキーワード。
    let keywords: [String]
    let scope: Scope
    /// 位置として報告するグループ（nil なら一致した全体）。
    let reportGroup: String?
    let validate: ((PatternMatch, String?) -> Bool)?

    init(
        _ ruleID: String,
        _ label: String,
        _ pattern: String,
        caseInsensitive: Bool = false,
        keywords: [String],
        scope: Scope = .line,
        reportGroup: String? = nil,
        validate: ((PatternMatch, String?) -> Bool)? = nil
    ) {
        self.ruleID = ruleID
        self.label = label
        var options: NSRegularExpression.Options = []
        if caseInsensitive { options.insert(.caseInsensitive) }
        // 規則は固定の文字列なので、作れなければプログラムの誤り。
        self.regex = try! NSRegularExpression(pattern: pattern, options: options)
        self.groupNames = SecretPattern.namedGroups(in: pattern)
        self.keywords = keywords.map { $0.lowercased() }
        self.scope = scope
        self.reportGroup = reportGroup
        self.validate = validate
    }

    private static let groupNameRegex = try! NSRegularExpression(pattern: #"\(\?<([A-Za-z][A-Za-z0-9]*)>"#)

    static func namedGroups(in pattern: String) -> [String] {
        let ns = pattern as NSString
        return groupNameRegex.matches(in: pattern, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1))
        }
    }
}

/// JavaScript の \b（ASCII の単語境界）。
let asciiWordBoundary = #"(?:(?<=[A-Za-z0-9_])(?![A-Za-z0-9_])|(?<![A-Za-z0-9_])(?=[A-Za-z0-9_]))"#

/// NSRegularExpression の小さな便利関数。
extension NSRegularExpression {
    convenience init(_ pattern: String, caseInsensitive: Bool = false) {
        try! self.init(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }

    func test(_ text: String) -> Bool {
        firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    /// 最初の一致（グループ 0 か指定の番号）。
    func firstString(in text: String, group: Int = 0) -> String? {
        let ns = text as NSString
        guard let m = firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              group < m.numberOfRanges, m.range(at: group).location != NSNotFound else { return nil }
        return ns.substring(with: m.range(at: group))
    }

    /// JavaScript の text.split(regex, 1)[0]（最初の一致より前の部分）。
    func prefixBeforeFirstMatch(in text: String) -> String {
        let ns = text as NSString
        guard let m = firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return text }
        return ns.substring(to: m.range.location)
    }
}

// MARK: - 見本の値（secretlint の helper/dummy-value.ts）

enum DummyValue {
    private static let minRunLength = 16
    private static let minRunRatio = 0.25
    private static let urlWithCredentials = NSRegularExpression(#"://[^/?#]*@"#)
    private static let sequences: [String] = [
        String(repeating: "0123456789", count: 2),
        String(repeating: "123456789", count: 2),
        String(repeating: "0123456789abcdef", count: 2),
        String(repeating: "1234567890abcdef", count: 2),
        String(repeating: "abcdefghijklmnopqrstuvwxyz", count: 2),
        "abcdefghijklmnopqrstuvwxyz0123456789",
        "abcdefghijklmnopqrstuvwxyz1234567890",
    ]

    /// continues[previous * 128 + code] が true なら、前の文字と同じか、並びの次の文字。
    private static let continues: [Bool] = {
        var table = [Bool](repeating: false, count: 128 * 128)
        func set(_ a: Character, _ b: Character) {
            for x in [String(a), String(a).uppercased()] {
                for y in [String(b), String(b).uppercased()] {
                    guard let xc = x.utf16.first, let yc = y.utf16.first, xc < 128, yc < 128 else { continue }
                    table[Int(xc) * 128 + Int(yc)] = true
                }
            }
        }
        for code in 0..<128 {
            let c = Character(String(UnicodeScalar(UInt8(code))).lowercased())
            set(c, c)
        }
        for sequence in sequences {
            let chars = Array(sequence)
            for i in 1..<chars.count {
                set(chars[i - 1], chars[i])
            }
        }
        return table
    }()

    static func isDummy(_ value: String) -> Bool {
        let hyphen: UInt16 = 0x2d
        var longestRun = 0
        var run = 0
        var length = 0
        var previous: UInt16 = hyphen
        for code in value.utf16 {
            if code == hyphen { continue }
            length += 1
            let continuesRun = code == previous
                || (code < 128 && previous < 128 && continues[Int(previous) * 128 + Int(code)])
            run = continuesRun ? run + 1 : 1
            previous = code
            longestRun = max(longestRun, run)
        }
        return longestRun >= minRunLength
            && Double(longestRun) >= Double(length) * minRunRatio
            && !urlWithCredentials.test(value)
    }
}

// MARK: - チェックサムなど

enum SecretChecks {
    static let base62 = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".utf16)

    static func crc32(_ text: String) -> UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for code in text.utf16 {
            crc ^= UInt32(code)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb8_8320 : crc >> 1
            }
        }
        return crc ^ 0xffff_ffff
    }

    /// GitHub の旧形式トークン（ghp_ など）の末尾6文字は、前の30文字の CRC32 を base62 にしたもの。
    private static let githubClassic = NSRegularExpression(#"^gh[pousr]_([A-Za-z0-9]{30})([A-Za-z0-9]{6})$"#)

    static func githubChecksumIsValid(_ token: String) -> Bool {
        guard let entropy = githubClassic.firstString(in: token, group: 1),
              let encoded = githubClassic.firstString(in: token, group: 2) else {
            return true  // 旧形式でなければ確かめない
        }
        var checksum: UInt64 = 0
        for code in encoded.utf16 {
            guard let index = base62.firstIndex(of: code) else { return false }
            checksum = checksum * 62 + UInt64(index)
        }
        return UInt64(crc32(entropy)) == checksum
    }

    /// Nuntiq のキーの末尾6文字は、ランダム部分の CRC32 を base62 にしたもの（上の桁から）。
    static func nuntiqChecksum(_ random: String) -> String {
        var value = crc32(random)
        var digits: [UInt16] = []
        for _ in 0..<6 {
            digits.insert(base62[Int(value % 62)], at: 0)
            value /= 62
        }
        return String(utf16CodeUnits: digits, count: digits.count)
    }

    /// base64url も受け付けて復号する。JavaScript の atob と同じく、パディングはなくてもよい。
    static func decodeBase64(_ text: String) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "="))
        guard s.count % 4 != 1 else { return nil }
        s += String(repeating: "=", count: (4 - s.count % 4) % 4)
        return Data(base64Encoded: s)
    }

    /// 1Password のサービスアカウントトークン: base64 を復号すると JSON のオブジェクトか配列になる。
    static func isJSONContainer(base64: String) -> Bool {
        guard let data = decodeBase64(base64),
              (try? JSONSerialization.jsonObject(with: data)) != nil else { return false }
        return true
    }

    /// Sentry の組織トークン: 正規の base64 で、復号すると数値の iat を持つ JSON オブジェクト。
    static func isSentryOrganizationPayload(_ payload: String) -> Bool {
        let base64 = payload.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = decodeBase64(base64) else { return false }
        // 末尾の = は省略してよいが、付いているなら数まで正しいこと。
        let canonical = data.base64EncodedString()
        guard base64 == canonical
            || base64 == canonical.trimmingCharacters(in: CharacterSet(charactersIn: "=")) else { return false }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let iat = object["iat"] as? NSNumber,
              CFGetTypeID(iat) != CFBooleanGetTypeID() else { return false }
        return iat.doubleValue.isFinite
    }
}

// MARK: - 秘密鍵（privatekey）

enum PrivateKeyCheck {
    private static let whitespaceOrEscapedNewline = NSRegularExpression(#"\s|\\n"#)
    private static let base64Body = NSRegularExpression(#"^[A-Za-z0-9+/]+=*$"#)
    private static let magic = NSRegularExpression(#"^(MI|b3BlbnNzaC1rZXktdjE)"#)

    static func isValid(_ body: String) -> Bool {
        let ns = body as NSString
        let content = whitespaceOrEscapedNewline.stringByReplacingMatches(
            in: body, range: NSRange(location: 0, length: ns.length), withTemplate: ""
        )
        return base64Body.test(content) && content.utf16.count >= 100 && magic.test(content)
    }
}

// MARK: - URL のパスワード（basicauth）と接続文字列（database-connection-string）

enum CredentialChecks {
    // basicauth
    private static let basicIgnored = [
        "localhost", "127.0.0.1", "password", "mypassword", "myusername",
        "{password}", "${password}", "{{password}}", "{username}", "${username}", "{{username}}",
        "YOUR_PASSWORD", "YOUR_USERNAME", "REPLACE_WITH_PASSWORD", "REPLACE_WITH_USERNAME",
    ]
    private static let basicVariablePatterns = [
        NSRegularExpression(#"\$\{[^}]{1,50}\}"#),
        NSRegularExpression(#"\{\{[^}]{1,50}\}\}"#),
        NSRegularExpression(#"\{[^}]{1,50}\}"#),
        NSRegularExpression(#"%[A-Z_]{1,30}%"#),
        NSRegularExpression(#"\$[A-Z_]{1,30}"#),
    ]
    private static let repeated = NSRegularExpression(#"^(.)\1{3,}$"#)

    private static func basicIsVariable(_ s: String) -> Bool {
        basicVariablePatterns.contains { $0.test(s) }
    }

    static func isLikelyRealBasicAuth(user: String, password: String) -> Bool {
        guard user.utf16.count >= 2, !basicIsVariable(user),
              !basicIgnored.contains(where: { user.lowercased().contains($0.lowercased()) }) else { return false }
        guard password.utf16.count >= 4, !basicIsVariable(password),
              !basicIgnored.contains(where: { password.lowercased().contains($0.lowercased()) }),
              !repeated.test(password) else { return false }
        return true
    }

    // database-connection-string
    private static let dbIgnored = [
        "password", "username", "secret", "mypassword", "myusername", "root", "admin", "user", "pass",
        "{password}", "${password}", "{{password}}", "{username}", "${username}", "{{username}}",
        "YOUR_PASSWORD", "YOUR_USERNAME", "REPLACE_WITH_PASSWORD",
    ]
    private static let dbVariablePatterns = [
        NSRegularExpression(#"\$\{[^}]{1,50}\}"#),
        NSRegularExpression(#"\{\{[^}]{1,50}\}\}"#),
        NSRegularExpression(#"\{[^}]{1,50}\}"#),
        NSRegularExpression(#"%[A-Z_]{1,30}%"#),
        NSRegularExpression(#"\$[A-Z_]{1,30}"#),
        NSRegularExpression(#"\$\([^)]{1,50}\)"#),
        NSRegularExpression(#"^\$[a-z_][a-z0-9_]{0,30}$"#, caseInsensitive: true),
    ]
    private static let bracketPlaceholder = NSRegularExpression(#"^(?:\[[^\]]{1,100}\]|<[^>]{1,100}>|\*\*[^*]{1,100}\*\*)$"#)
    private static let maskedValue = NSRegularExpression(#"^[*•.]{3,}$"#)
    private static let placeholderWords = NSRegularExpression(
        #"^(?:(?:your|my|the|some|new|db|database|test|dev|local|user|app|root|admin|postgres|mysql|mongo|example|sample|dummy|strong|secure|super|change|me|replace|with|insert|enter|here|password|passwd|pass|pwd|secret|placeholder)[-_]?)+$"#,
        caseInsensitive: true
    )
    private static let placeholderMainWord = NSRegularExpression(
        #"pass|pwd|secret|placeholder|your|changeme|change[-_]me"#,
        caseInsensitive: true
    )
    private static let loopbackHost = NSRegularExpression(
        #"^(?:localhost|127(?:\.[0-9]{1,3}){3}|0\.0\.0\.0|\[::1\]|host\.docker\.internal)$"#,
        caseInsensitive: true
    )
    private static let singleLabelHost = NSRegularExpression(#"^[a-z0-9_-]+$"#, caseInsensitive: true)
    private static let reservedDomain = NSRegularExpression(
        #"\.(?:test|example|invalid|localhost)\.?$|(?:^|\.)example\.(?:com|net|org)\.?$"#,
        caseInsensitive: true
    )
    private static let maxHostLength = 100
    private static let bracketHostList = NSRegularExpression(#"^\[([^\[\]]*[g-z,][^\[\]]*)\]"#, caseInsensitive: true)
    private static let hostOption = NSRegularExpression(#"(?:^|[&;])host(?:addr)?="#, caseInsensitive: true)
    private static let closingQuote = NSRegularExpression(#"["'`](?=[,;:)\]}>\\]|$)"#)
    private static let hostWithoutPort = NSRegularExpression(#"^(?:\{\{[^}]*\}\}|\$?\{[^}]*\}|\$\([^)]*\)|\$(?![{(])|[^:{$])+"#)
    private static let hostName = NSRegularExpression(#"^(?:\[[0-9a-f:.]+\]|[^:"'`,;)\]}<>\\]+)"#, caseInsensitive: true)

    private static func dbIsVariable(_ s: String) -> Bool {
        dbVariablePatterns.contains { $0.test(s) }
    }

    private static func isPlaceholder(_ password: String) -> Bool {
        bracketPlaceholder.test(password)
            || maskedValue.test(password)
            || (placeholderMainWord.test(password) && placeholderWords.test(password))
    }

    static func isLikelyRealDatabaseCredential(username: String, password: String) -> Bool {
        if username == password { return false }
        if password.utf16.count < 4 { return false }
        if dbIsVariable(password) { return false }
        let lower = password.lowercased()
        if dbIgnored.contains(where: { lower == $0.lowercased() }) { return false }
        if username.contains("[^") || password.contains("[^") { return false }
        if isPlaceholder(password) { return false }
        if repeated.test(password) { return false }
        return true
    }

    /// 接続先がこの Mac・コンテナの中・例示用のドメイン・変数だけなら true。
    static func isLocalOrPlaceholderHost(hosts: String, options: String) -> Bool {
        if hosts.utf16.count >= maxHostLength { return false }
        let ownOptions = closingQuote.prefixBeforeFirstMatch(in: options)
        if hostOption.test(ownOptions) { return false }
        let ownHosts = closingQuote.prefixBeforeFirstMatch(in: hosts)
        let hostList: String
        if let at = ownHosts.range(of: "@", options: .backwards) {
            hostList = String(ownHosts[at.upperBound...])
        } else {
            hostList = ownHosts
        }
        let list = bracketHostList.firstString(in: hostList, group: 1) ?? hostList
        return list.components(separatedBy: ",").allSatisfy { host in
            let name = hostName.firstString(in: host) ?? ""
            return loopbackHost.test(name)
                || singleLabelHost.test(name)
                || reservedDomain.test(name)
                || dbIsVariable(hostWithoutPort.firstString(in: host) ?? "")
        }
    }

    static func validateDatabaseURL(_ match: PatternMatch, _ fileName: String?) -> Bool {
        guard let username = match.group("username"), !username.isEmpty,
              let password = match.group("password"), !password.isEmpty else { return false }
        guard isLikelyRealDatabaseCredential(username: username, password: password) else { return false }
        if let host = match.group("host"), !host.isEmpty,
           isLocalOrPlaceholderHost(hosts: host, options: match.group("options") ?? "") {
            return false
        }
        return true
    }
}

// MARK: - GCP のサービスアカウントキー（JSON）

enum GCPServiceAccount {
    private static let privateKeyPattern = NSRegularExpression(#"-----BEGIN\s?(DSA|RSA|EC|PGP|OPENSSH)?\s?PRIVATE KEY"#)

    /// secretlint は拡張子 .json のファイルだけを調べる。名前のないクリップボードでも調べる。
    static func find(in text: String, fileName: String?) -> SecretFinding? {
        if let fileName, !fileName.lowercased().hasSuffix(".json") { return nil }
        guard text.contains("private_key_id"),
              let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["private_key_id"] != nil,
              let privateKey = object["private_key"] as? String,
              privateKeyPattern.test(privateKey) else { return nil }
        let length = (text as NSString).length
        return SecretFinding(
            ruleID: "gcp",
            label: "Google Cloud のサービスアカウントキー",
            range: NSRange(location: 0, length: length),
            text: text
        )
    }
}

// MARK: - コピーへの当てはめ

extension ClipCapture {
    /// 秘密情報の扱いを当てはめる。履歴に残さないときは capture が nil になる。
    /// 調べるのはテキストだけ（画像の中の文字やファイルは対象外）。
    public func applyingSecretPolicy(_ handling: SecretHandling) -> (capture: ClipCapture?, findings: [SecretFinding]) {
        guard handling != .off, kind == .text || kind == .color, let text else { return (self, []) }
        let findings = SecretScanner.scan(text)
        guard !findings.isEmpty else { return (self, []) }
        switch handling {
        case .skip, .off:
            return (nil, findings)
        case .mask:
            // 書式付きのデータにも同じ値が入っているので、伏せ字にしたテキストだけを残す。
            let masked = SecretScanner.masked(text, findings: findings)
            return (ClipCapture.text(masked, sourceBundleID: sourceBundleID, sourceAppName: sourceAppName), findings)
        }
    }
}
