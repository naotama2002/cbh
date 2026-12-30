import XCTest
@testable import ClipCore

/// secretlint（MIT License, © azu）のテスト用データで、移植した規則が同じ結果になるか確かめる。
/// Fixtures/secretlint/<規則>/<ケース>.json に、元の入力と secretlint が報告した値がある。
/// 見本の秘密情報（偽物）が本物と間違われないよう、各バイトを 0x5A と XOR してから base64 にしてある。
/// 既定以外の設定を使うケースと、バイナリ（.p12）のケースは取り込んでいない。
final class SecretlintSnapshotTests: XCTestCase {
    private struct Expected: Decodable {
        struct Item: Decodable {
            let rule: String
            let text: String
        }
        let fileName: String
        let input: String
        let expected: [Item]
    }

    /// secretlint のテストは規則を 1 つずつ動かすが、ここでは全部の規則を同時に動かす。
    /// そのため、同じ値を別の規則も見つけるケースでは、その規則の結果を比べる対象から外す。
    private static let overlappingRules: [String: Set<String>] = [
        "npm/package.json-has-x-oauth-basic": ["basicauth"],
        "npm/package-lock.json-has-x-oauth-basic": ["basicauth"],
    ]

    private static func decode(_ encoded: String) -> String? {
        guard let data = Data(base64Encoded: encoded) else { return nil }
        return String(data: Data(data.map { $0 ^ 0x5A }), encoding: .utf8)
    }

    func testMatchesSecretlintSnapshots() throws {
        let root = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
            .appendingPathComponent("secretlint")
        let fm = FileManager.default
        var checked = 0
        var failures: [String] = []
        for rule in try fm.contentsOfDirectory(atPath: root.path).sorted() where !rule.hasPrefix(".") {
            let ruleDir = root.appendingPathComponent(rule)
            for caseFile in try fm.contentsOfDirectory(atPath: ruleDir.path).sorted() where caseFile.hasSuffix(".json") {
                let caseName = String(caseFile.dropLast(5))
                let expected = try JSONDecoder().decode(
                    Expected.self,
                    from: Data(contentsOf: ruleDir.appendingPathComponent(caseFile))
                )
                let input = try XCTUnwrap(Self.decode(expected.input))
                let ignored = Self.overlappingRules["\(rule)/\(caseName)"] ?? []
                let found = SecretScanner.scan(input, fileName: expected.fileName)
                    .filter { !ignored.contains($0.ruleID) }
                    .map { "\($0.ruleID)|\($0.text)" }
                    .sorted()
                let want = try expected.expected.map { item -> String in
                    let text = try XCTUnwrap(Self.decode(item.text))
                    return "\(item.rule)|\(text)"
                }.sorted()
                if found != want {
                    // 値そのものは出さず、規則名と長さだけ出す。
                    func describe(_ items: [String]) -> String {
                        items.map { item in
                            let parts = item.split(separator: "|", maxSplits: 1)
                            return "\(parts.first ?? "")(\(parts.count > 1 ? parts[1].count : 0)文字)"
                        }.joined(separator: ", ")
                    }
                    let missing = want.filter { !found.contains($0) }
                    let extra = found.filter { !want.contains($0) }
                    failures.append("\(rule)/\(caseName): 見つからなかった [\(describe(missing))] 余分 [\(describe(extra))]")
                }
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 150)
        XCTAssertTrue(failures.isEmpty, "\(failures.count) / \(checked) 件が secretlint と違う:\n" + failures.joined(separator: "\n"))
    }
}

final class SecretPolicyTests: XCTestCase {
    // テスト用の偽の値（チェックサムが合う形のものだけ規則に当たる）
    private let slackToken = "xoxb-123456789012-1234567890123-" + "Q7wE2rT9yU4iO1pA3sD5fG8h"

    func testSkipAndMask() throws {
        let text = "token: \(slackToken) です"
        let capture = try XCTUnwrap(ClipCapture.text(text))

        let skipped = capture.applyingSecretPolicy(.skip)
        XCTAssertNil(skipped.capture)
        XCTAssertEqual(skipped.findings.map(\.ruleID), ["slack"])

        let masked = capture.applyingSecretPolicy(.mask)
        XCTAssertEqual(masked.capture?.text, "token: *** です")

        let off = capture.applyingSecretPolicy(.off)
        XCTAssertEqual(off.capture, capture)
        XCTAssertTrue(off.findings.isEmpty)
    }

    func testOrdinaryTextIsKept() throws {
        let capture = try XCTUnwrap(ClipCapture.text("ふつうのメモ https://example.com/path?q=1"))
        let result = capture.applyingSecretPolicy(.skip)
        XCTAssertEqual(result.capture, capture)
        XCTAssertTrue(result.findings.isEmpty)
    }

    func testDatabaseURLWithLocalHostIsNotSecret() {
        XCTAssertTrue(SecretScanner.scan("postgres://app:S3cr3tPassw0rd@localhost:5432/db").isEmpty)
        XCTAssertEqual(
            SecretScanner.scan("postgres://app:S3cr3tPassw0rd@db.prod.internal.co:5432/db").map(\.ruleID),
            ["database-connection-string"]
        )
    }

    func testDummyValuesAreIgnored() {
        XCTAssertTrue(DummyValue.isDummy("glpat-xxxxxxxxxxxxxxxxxxxx"))
        XCTAssertTrue(DummyValue.isDummy("glpat-0123456789abcdefghij"))
        XCTAssertFalse(DummyValue.isDummy("glpat-" + "Zq8vN3kT1pLm6wXc2RbY"))
    }

    func testMaskMergesOverlaps() {
        let text = "abcdefghij"
        let findings = [
            SecretFinding(ruleID: "a", label: "", range: NSRange(location: 1, length: 4), text: ""),
            SecretFinding(ruleID: "b", label: "", range: NSRange(location: 3, length: 4), text: ""),
        ]
        XCTAssertEqual(SecretScanner.masked(text, findings: findings), "a***hij")
    }
}
