#!/usr/bin/env bash
# make sonarqube が使う。admin の初期パスワードを変え、CI が使うトークンを作って、Secret に入れる。
# 何度実行してもよい(使えるパスワードとトークンがあれば、そのまま使う)。
#   KUBECTL         kubectl のコマンド
#   SONARQUBE_URL   画面の URL(このスクリプトから API を呼ぶ)
set -euo pipefail

: "${KUBECTL:?}" "${SONARQUBE_URL:?}"

# 認証情報は標準入力(-K -)で渡す(コマンドの引数に書くと、プロセスの一覧に残るため)
# 使い方: api '<ユーザー名>:<パスワード>' <API のパス> [curl の引数...]
api() {
  local credentials="$1" path="$2"
  shift 2
  printf 'user = "%s"\n' "$credentials" | curl -fsS --max-time 30 -K - "$SONARQUBE_URL/api/$path" "$@"
}
valid() { [[ "$(api "$1" authentication/validate 2>/dev/null || true)" == '{"valid":true}' ]]; }
secret() { $KUBECTL -n "$1" get secret "$2" -o jsonpath="{.data.$3}" 2>/dev/null | base64 -d || true; }

echo "SonarQube の準備ができるまで待つ"
for _ in $(seq 1 120); do
  status="$(curl -fsS --max-time 10 "$SONARQUBE_URL/api/system/status" 2>/dev/null || true)"
  [[ "$status" == *'"status":"UP"'* ]] && break
  sleep 5
done
[[ "$status" == *'"status":"UP"'* ]] || { echo "SonarQube の準備ができません: ${status:-応答なし}" >&2; exit 1; }

password="$(secret sonarqube sonarqube-admin password)"
if [[ -z "$password" ]]; then
  # 大文字、小文字、数字、記号を含む 12 文字以上、という決まりがある
  password="Pfe-$(openssl rand -hex 12)"
  printf '%s' "$password" \
    | $KUBECTL -n sonarqube create secret generic sonarqube-admin --from-file=password=/dev/stdin --dry-run=client -o yaml \
    | $KUBECTL apply --server-side -f -
fi
if ! valid "admin:$password"; then
  printf 'user = "admin:admin"\ndata-urlencode = "login=admin"\ndata-urlencode = "previousPassword=admin"\ndata-urlencode = "password=%s"\n' "$password" \
    | curl -fsS --max-time 30 -K - -X POST "$SONARQUBE_URL/api/users/change_password"
  echo "admin の初期パスワードを変えました"
fi

# 解析だけができるトークン。CI(Tekton)は、クラスターの中の URL で接続する
$KUBECTL create namespace ci --dry-run=client -o yaml | $KUBECTL apply -f - > /dev/null
token="$(secret ci sonarqube token)"
if [[ -z "$token" ]] || ! valid "$token:"; then
  api "admin:$password" user_tokens/revoke -X POST --data-urlencode name=ci
  token="$(api "admin:$password" user_tokens/generate -X POST --data-urlencode name=ci --data-urlencode type=GLOBAL_ANALYSIS_TOKEN \
    | sed -E 's/.*"token":"([^"]+)".*/\1/')"
  printf '%s' "$token" \
    | $KUBECTL -n ci create secret generic sonarqube --from-literal=url=http://sonarqube.sonarqube.svc:9000 --from-file=token=/dev/stdin \
      --dry-run=client -o yaml \
    | $KUBECTL apply --server-side --force-conflicts -f -
fi
