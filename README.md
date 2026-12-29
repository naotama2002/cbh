# クリップボード履歴（ClipboardHistory）

Tinycast のクリップボード履歴を置き換えるための、自作の macOS メニューバーアプリです。
強い権限を外のアプリに渡さずに済むよう、中身をすべて自分で読める形で作っています。

## 方針

- **外部と通信しない。** ネットワークを使う部品を入れていません。`scripts/check-no-network.sh` がビルドのたびに確かめます。
- **外部ライブラリを使わない。** Apple の標準フレームワーク（AppKit・SwiftUI・SQLite・Vision など）だけです。
- **データはこの Mac の中だけ。** `~/Library/Application Support/ClipboardHistory/` に保存します（フォルダは自分だけが読める設定）。
- **パスワードは記録しない。** パスワード管理アプリが「機密」の印を付けたコピーと、除外アプリからのコピーは読みません。

## 必要な権限

| 権限 | 使う理由 | 許可しないと |
|---|---|---|
| アクセシビリティ | 選んだ項目を前のアプリに貼り付ける（⌘V を送る） | クリップボードへのコピーまで。⌘V は自分で押す |
| 他のアプリからのペースト（新しい macOS） | 裏でコピーを記録する | 記録のたびに確認が出る。「常に許可」を選ぶ |

画面収録・入力監視・フルディスクアクセスは使いません。グローバルショートカットは Carbon の仕組みを使うので、入力監視の許可は要りません。

## できること

Tinycast のクリップボード履歴の機能を一通り入れています（iCloud 同期を除く）。一覧は [docs/FEATURES.md](docs/FEATURES.md)。

| 操作 | キー |
|---|---|
| 履歴を開く | ⇧⌘V（設定で変更可） |
| 貼り付け | ↩ |
| クリップボードにコピー | ⌘↩ |
| プレーンテキストで貼り付け | ⌃⌘↩ |
| 貼り付けてウィンドウを開いたまま | ⌥↩ |
| 種類で絞り込む | ⌘P |
| ピン留め／外す | ⌘. |
| 編集 | ⌘E |
| 画像のテキストをコピー | ⇧⌘T |
| Finder で表示 | ⌘F |
| Quick Look | ⌘Y |
| ピン留めした項目を貼り付け | ⌘1〜⌘9、⌘0 |
| 削除 | ⌃X |
| すべて削除（ピン留めは残す） | ⌃⇧X を2回 |
| 操作の一覧 | ⌘K |
| 閉じる | esc |

## ビルドと起動

必要なもの: macOS 14 以降、Xcode（またはコマンドラインツール）の Swift 5.10 以降。

```bash
git clone https://github.com/naotama2002/clipboard-history.git
cd clipboard-history
swift test                      # 中核部分のテスト
INSTALL=1 ./scripts/build-app.sh   # ビルドして ~/Applications に入れて起動
```

### 作り直しても許可が消えないようにする（おすすめ）

既定のアドホック署名では、作り直すたびに macOS が別のアプリと見なし、アクセシビリティの許可をやり直すことになります。
自己署名の証明書で署名すると、許可が引き継がれます。

1. キーチェーンアクセスを開き、メニューの「キーチェーンアクセス」→「証明書アシスタント」→「証明書を作成…」
2. 名前を `ClipboardHistory Dev`、証明書のタイプを「コード署名」にして作成
3. `SIGN_IDENTITY="ClipboardHistory Dev" INSTALL=1 ./scripts/build-app.sh`

## 構成

```
Sources/ClipCore/          画面を持たない中核（保存・検索・分類・設定）。テスト対象
Sources/ClipboardHistory/  メニューバーアプリ（AppKit / SwiftUI）
Tests/ClipCoreTests/       中核のテスト
scripts/                   ビルド・確認用のスクリプト
```
