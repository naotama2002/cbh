#!/bin/bash
# ClipboardHistory.app を作る。
#
#   ./scripts/build-app.sh              # リリースビルド → build/ClipboardHistory.app
#   SIGN_IDENTITY="ClipboardHistory Dev" ./scripts/build-app.sh
#   INSTALL=1 ./scripts/build-app.sh    # ~/Applications にも入れる
#
# 署名について:
#   既定は「アドホック署名」（SIGN_IDENTITY="-"）。この場合、作り直すたびに
#   アクセシビリティの許可をやり直す必要があります。キーチェーンアクセスで自己署名の
#   「コード署名」証明書を作り、その名前を SIGN_IDENTITY に渡すと、許可が引き継がれます。
#   手順は README.md を参照。
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

./scripts/check-no-network.sh

swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

rm -rf build/ClipboardHistory.app
mkdir -p build/ClipboardHistory.app/Contents/MacOS build/ClipboardHistory.app/Contents/Resources
cp "$BIN_DIR/ClipboardHistory" build/ClipboardHistory.app/Contents/MacOS/ClipboardHistory
cp Resources/Info.plist build/ClipboardHistory.app/Contents/Info.plist

codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" build/ClipboardHistory.app
codesign --verify --verbose=2 build/ClipboardHistory.app

echo "できました: build/ClipboardHistory.app"

if [[ "${INSTALL:-0}" == "1" ]]; then
  mkdir -p "$HOME/Applications"
  pkill -x ClipboardHistory 2>/dev/null || true
  rm -rf "$HOME/Applications/ClipboardHistory.app"
  cp -R build/ClipboardHistory.app "$HOME/Applications/ClipboardHistory.app"
  echo "インストールしました: ~/Applications/ClipboardHistory.app"
  open "$HOME/Applications/ClipboardHistory.app"
fi
