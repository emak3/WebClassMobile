#!/bin/bash
# 公開してはいけないものが、リポジトリに入っていないかを確かめる
set -euo pipefail
cd "$(dirname "$0")/.."
failed=0
report() { if [ -n "$2" ]; then echo "$1:" >&2; echo "$2" >&2; failed=1; fi; }

report "鍵や自分用の設定のファイル" "$(git ls-files | grep -E '(^|/)(Local\.xcconfig|wrangler\.local\.toml|\.dev\.vars|\.env)$|\.(p8|p12|mobileprovision|ipa)$' || true)"
report "学校のアドレス" "$(git grep -nIiE '[a-z0-9-]+\.(ac|ed)\.jp|[a-z0-9-]+\.edu\b' -- ':!scripts/check_private.sh' || true)"
report "秘密鍵の中身" "$(git grep -nIE '^[[:space:]"]*MI[GIE][A-Za-z0-9+/]{40,}' || true)"
report "合図のサーバーの場所や合言葉" "$(git grep -nIE '^(PUSH_SERVER|PUSH_KEY|DEVELOPMENT_TEAM)[[:space:]]*=[[:space:]]*[^[:space:]]' -- '*.xcconfig' || true)"
report "Cloudflare の公開先" "$(git grep -nIE '[a-z0-9-]+\.[a-z0-9-]+\.workers\.dev' || true)"
[ "$failed" = 0 ] && echo "問題は見つかりませんでした。"
exit "$failed"
