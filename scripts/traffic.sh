#!/usr/bin/env bash
# ポータルにリクエストを送り、どのバージョンが応答したかを数える(Ch8)。
#   BASE_URL  送り先(例: http://dev.localhost:8080)
#   COUNT     送る回数
#   HEADER    付けるヘッダー(例: "x-canary: true")。空のときは付けない
set -euo pipefail

BASE_URL="${BASE_URL:-http://localhost:8080}"
COUNT="${COUNT:-100}"
HEADER="${HEADER:-}"

args=(-sS --max-time 20)
if [[ -n "$HEADER" ]]; then
  args+=(-H "$HEADER")
fi

for ((i = 0; i < COUNT; i++)); do
  # 応答は {"service":"loan-portal-service","message":"...","version":"sha-1234567"}
  body="$(curl "${args[@]}" -f "$BASE_URL/api/hello" 2>/dev/null || echo '"version":"(エラー)"')"
  version="$(sed -n 's/.*"version":"\([^"]*\)".*/\1/p' <<< "$body")"
  echo "${version:-(バージョンを返さない古いイメージ)}"
done | sort | uniq -c | sort -rn
