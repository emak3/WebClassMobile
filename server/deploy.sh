#!/bin/bash
# 合図のサーバーを Cloudflare に公開し、アプリのビルド設定に場所を書き込む。
# 鍵と合言葉は Cloudflare に直接送り、画面にもリポジトリにも残さない。
# 使い方: server/deploy.sh [AuthKey_XXXXXXXXXX.p8 の場所]
set -euo pipefail
cd "$(dirname "$0")"
local=../Local.xcconfig
value() { sed -n "s/^$1 *= *//p" "$local" | tail -1; }

if [ ! -f "$local" ]; then
  read -rp "Apple のチーム ID: " team
  read -rp "アプリの ID(com.example.webclass のような、自分だけのもの): " app
  (umask 077; printf 'APP_ID = %s\nDEVELOPMENT_TEAM = %s\nCODE_SIGN_ENTITLEMENTS = Push.entitlements\nPUSH_SERVER =\nPUSH_KEY = %s\n' "$app" "$team" "$(openssl rand -hex 32)" > "$local")
fi
team=$(value DEVELOPMENT_TEAM) secret=$(value PUSH_KEY) app=$(value APP_ID)
[ -n "$team" ] && [ -n "$secret" ] && [ -n "$app" ] || { echo "Local.xcconfig に APP_ID、DEVELOPMENT_TEAM、PUSH_KEY が必要です。" >&2; exit 1; }
[[ "$app" =~ ^[A-Za-z0-9.-]+$ ]] || { echo "APP_ID に使えない文字があります。" >&2; exit 1; }

key=${1:-$(ls -t ~/Downloads/AuthKey_*.p8 2>/dev/null | head -1 || true)}
[ -f "$key" ] || { echo "AuthKey_….p8 が見つかりません。ダウンロードフォルダに置くか、場所を指定してください。" >&2; exit 1; }
id=$(basename "$key" .p8 | sed -E 's/^AuthKey_([A-Z0-9]{10}).*$/\1/')
[[ "$id" =~ ^[A-Z0-9]{10}$ ]] || { echo "ファイル名を AuthKey_(10文字のキー ID).p8 に戻してください。" >&2; exit 1; }
openssl pkey -in "$key" -noout 2>/dev/null || { echo "$key は鍵として読めません。" >&2; exit 1; }
echo "使う鍵: $(basename "$key")"

export WRANGLER_HIDE_BANNER=true WRANGLER_SEND_METRICS=false
# 決まった版を使う。Node.js が古くても動くよう、対応する版も一緒に取り寄せる
wrangler() { npx --yes -p node@22 -p wrangler@4.177.0 wrangler "$@"; }
# 作られた保存場所の番号などがリポジトリに入らないよう、写しを使う
sed "s/^APNS_TOPIC = .*/APNS_TOPIC = \"$app\"/" wrangler.toml > wrangler.local.toml
if [ "${DRY_RUN:-}" ]; then wrangler deploy --config wrangler.local.toml --dry-run; exit; fi

wrangler whoami 2>&1 | grep -q "You are logged in" || wrangler login
out=$(mktemp); trap 'rm -f "$out"' EXIT
WRANGLER_OUTPUT_FILE_PATH=$out wrangler deploy --config wrangler.local.toml
KEY_FILE=$key KEY_ID=$id TEAM=$team SECRET=$secret node -e '
  const { KEY_FILE, KEY_ID, TEAM, SECRET } = process.env;
  process.stdout.write(JSON.stringify({ APNS_KEY: require("fs").readFileSync(KEY_FILE, "utf8"), APNS_KEY_ID: KEY_ID, APNS_TEAM_ID: TEAM, DEVICE_KEY: SECRET }))' |
  wrangler secret bulk --config wrangler.local.toml
host=$(node -e '
  const lines = require("fs").readFileSync(process.argv[1], "utf8").split("\n").filter(Boolean).map(l => JSON.parse(l));
  const url = lines.flatMap(l => l.targets || []).find(t => t.includes(".workers.dev")) || "";
  process.stdout.write(url.replace(/^https?:\/\//, "").replace(/\/.*$/, ""))' "$out")
[ -n "$host" ] || { echo "公開した場所を読み取れませんでした。上に出た workers.dev のアドレスを Local.xcconfig の PUSH_SERVER に書いてください。" >&2; exit 1; }
sed -i '' "s/^PUSH_SERVER *=.*/PUSH_SERVER = $host/" "$local"
echo
echo "公開しました: $host"
echo "アプリをビルドし直して端末に入れると、合図が届くようになります。"
