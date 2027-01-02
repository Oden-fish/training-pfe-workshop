#!/usr/bin/env bash
# make backstage-token が使う。Backstage が環境リポジトリに PR を出すためのトークンを、Secret に入れる。
# トークンは標準入力で受け取る(コマンドの引数に書くと、シェルの履歴やプロセスの一覧に残るため)。
set -euo pipefail

: "${KUBECTL:?}"

if [[ -t 0 ]]; then
  read -rsp "環境リポジトリのトークン: " token
  echo >&2
else
  # 最後に改行が無い入力や、空の入力では read が失敗を返すので、ここでは止めない(空かどうかは下で調べる)
  read -r token || true
fi
if [[ -z "$token" ]]; then
  echo "トークンが空です" >&2
  exit 1
fi

printf '%s' "$token" \
  | $KUBECTL -n backstage create secret generic github-token --from-file=token=/dev/stdin --dry-run=client -o yaml \
  | $KUBECTL apply --server-side --force-conflicts -f -

# トークンは起動のときに読むので、作り直す
$KUBECTL -n backstage rollout restart deployment/backstage
$KUBECTL -n backstage rollout status deployment/backstage --timeout=600s
