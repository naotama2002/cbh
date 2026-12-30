# secretlint のテスト用データ（MIT License, © azu）を cbh のテスト用に取り込む。
# 使い方: python3 -I scripts/import-secretlint-fixtures.py <secretlint>/packages/@secretlint/core/test/builtin/rules Tests/ClipCoreTests/Fixtures/secretlint
# 既定以外の設定を使うケースとバイナリのケースは飛ばす。
# ただし options.ts がファイル名（inputFilePath）を指定するだけなら取り込む（名前は output.json の filePath と同じ）。
# 秘密情報の見本（偽物）は、GitHub の push protection などに本物と間違われないよう、
# 各バイトを 0x5A と XOR してから base64 にして保存する（テスト側で元に戻す）。
import base64, json, os, re, shutil, sys
src = sys.argv[1]   # .../core/test/builtin/rules
dst = sys.argv[2]   # Tests/ClipCoreTests/Fixtures/secretlint
rules = "aws gcp privatekey npm basicauth slack sendgrid shopify stripe github gitlab grafana openai anthropic groq huggingface linear notion 1password database-connection-string hashicorp-vault vercel databricks docker figma cloudflare tailscale digitalocean doppler nuntiq postman pypi replicate rubygems sentry supabase telegram".split()
if os.path.exists(dst):
    shutil.rmtree(dst)
count = 0; skipped = []

def only_sets_file_name(path):
    """options.ts の中身が inputFilePath の指定だけなら True。"""
    source = open(path, encoding="utf-8").read()
    return re.search(r'\boptions\b[^={]*=\s*\{\s*inputFilePath:\s*"[^"]*",?\s*\}', source) is not None

for r in rules:
    sd = os.path.join(src, r, "snapshots")
    for case in sorted(os.listdir(sd)):
        cd = os.path.join(sd, case)
        names = os.listdir(cd)
        if ".secretlintrc.json" in names or (
            "options.ts" in names and not only_sets_file_name(os.path.join(cd, "options.ts"))
        ):
            skipped.append(f"{r}/{case} (options)"); continue
        out = json.load(open(os.path.join(cd, "output.json"), encoding="utf-8"))
        fname = os.path.basename(out["filePath"])
        raw = open(os.path.join(cd, fname), "rb").read()
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            skipped.append(f"{r}/{case} (binary)"); continue
        u16 = text.encode("utf-16-le")
        expected = []
        for m in out["messages"]:
            a, b = m["range"]
            expected.append({"rule": m["ruleId"].replace("@secretlint/secretlint-rule-", ""), "text": u16[a*2:b*2].decode("utf-16-le")})
        od = os.path.join(dst, r)
        os.makedirs(od, exist_ok=True)
        enc = lambda b: base64.b64encode(bytes(x ^ 0x5A for x in b)).decode("ascii")
        doc = {"fileName": fname, "input": enc(raw),
               "expected": [{"rule": e["rule"], "text": enc(e["text"].encode("utf-8"))} for e in expected]}
        json.dump(doc, open(os.path.join(od, case.replace(" ", "_") + ".json"), "w", encoding="utf-8"), indent=1)
        count += 1
print("cases", count); print("skipped", len(skipped)); print("\n".join(skipped))
