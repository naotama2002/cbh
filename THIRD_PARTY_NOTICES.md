# Third-party notices

このソフトウェアには、次のソフトウェアから移植・同梱したものが含まれています。

## secretlint

- 公開元: https://github.com/secretlint/secretlint
- 使っている部分:
  - `Sources/ClipCore/SecretRules.swift` と `Sources/ClipCore/SecretScanner.swift` の検出規則（`@secretlint/secretlint-rule-preset-recommend` と `packages/@secretlint/core/src/helper/dummy-value.ts` を Swift に移植）
  - `Tests/ClipCoreTests/Fixtures/secretlint/`（`packages/@secretlint/core/test/builtin/rules/*/snapshots` のテスト用データ。偽の秘密情報が本物と間違われないよう、XOR と base64 で変換してある）
- 移植元の版: 2026-12-30 時点の main ブランチ（16b5eb7）

```
MIT License

Copyright (c) 2020 azu

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
