#!/bin/bash
# 外部と通信するコードが入っていないことを確かめる。
# このアプリはクリップボードの中身を扱うので、ネットワークを使う部品は一切入れない方針。
set -euo pipefail
cd "$(dirname "$0")/.."

# 秘密情報の検出規則には URL の形（https://hooks.slack.com など）が入るので、URL の文字そのものではなく
# 通信に使う部品と、URL から読み込む呼び出しを探す。
pattern='URLSession|NWConnection|NWPathMonitor|import Network|CFNetwork|CFStream|SCNetworkReachability|WKWebView|import WebKit|NSURLConnection|socket\(|getaddrinfo|contentsOf: *URL\(string|URL\(string: *"https?:'

if grep -RInE "$pattern" Sources Package.swift; then
  echo "ネットワークを使うコードが見つかりました。上の行を確認してください。" >&2
  exit 1
fi

# 外部ライブラリを使わない方針（Package.swift に dependencies を書かない）。
if grep -nE '\.package\(' Package.swift; then
  echo "外部パッケージが追加されています。" >&2
  exit 1
fi

echo "OK: 外部通信のコードと外部パッケージはありません"
