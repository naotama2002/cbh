# ClipboardHistory 開発メモ（Claude 向け）

自作の macOS クリップボード履歴アプリ。Tinycast の代わり。Linear の TSU-168。

## 守ること
- 外部と通信するコードを入れない（URLSession、Network、WebKit など）。`./scripts/check-no-network.sh` が通ること。
- 外部パッケージを足さない（Package.swift に dependencies を書かない）。
- 画面の文言は日本語。

## コマンド
- テスト: `swift test`
- ビルド: `swift build -c release`
- アプリにする: `./scripts/build-app.sh`（`INSTALL=1` で ~/Applications に入れて起動、`SIGN_IDENTITY` で署名を指定）

## 構成
- `Sources/ClipCore`: AppKit を使わない中核。保存（SQLite）、検索、分類、設定。変更したらテストを足す。
- `Sources/ClipboardHistory`: メニューバーアプリ。`PaletteController` がキー操作と各操作、`PaletteView` が画面。

## 秘密情報の検出（secretlint の移植）
- `Sources/ClipCore/SecretRules.swift` は secretlint（MIT, © azu）のおすすめ規則の移植。出典の表示（README の謝辞と THIRD_PARTY_NOTICES.md）を消さないこと。
- JavaScript の `\b` `\w` `\d` は ASCII 限定なので、移植するときは ASCII の文字クラスに置き換える。
- secretlint の規則を取り込み直すときは、secretlint を clone して `python3 -I scripts/import-secretlint-fixtures.py <secretlint>/packages/@secretlint/core/test/builtin/rules Tests/ClipCoreTests/Fixtures/secretlint` でテスト用データを作り直し、`swift test` で差を確かめる。
