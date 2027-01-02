#!/usr/bin/env bash
# make signing-key が使う。イメージの署名の鍵の組(cosign)を作り、使う場所に登録する。
#   署名する側: 4 つのサービスの GitHub のシークレット、Tekton の Secret(名前空間 ci)
#   確かめる側: Kyverno が読む ConfigMap(名前空間 kyverno。公開鍵だけ)
# 何度実行してもよい。鍵は KEY_DIR に残し、2 回目からは同じ鍵を登録する。
#
#   KUBECTL   kubectl のコマンド
#   COSIGN    cosign のパス
#   KEY_DIR   鍵を置くディレクトリ(.gitignore に入れてある)
#   GITHUB    false のときは、GitHub のシークレットを登録しない
#   OWNER     対象のユーザーまたは Organization(既定: このリポジトリの Owner)
set -euo pipefail

: "${KUBECTL:?}" "${COSIGN:?}" "${KEY_DIR:?}"

REPOS=(
  training-pfe-loan-application-service
  training-pfe-loan-status-service
  training-pfe-loan-notification-service
  training-pfe-loan-portal-service
)

umask 077
mkdir -p "$KEY_DIR"
if [[ -f "$KEY_DIR/cosign.key" ]]; then
  echo "鍵: $KEY_DIR にあるものを使います"
else
  # 秘密鍵は、ここで作ったパスワードで暗号化される
  openssl rand -hex 24 | tr -d '\n' > "$KEY_DIR/cosign.password"
  COSIGN_PASSWORD="$(cat "$KEY_DIR/cosign.password")" "$COSIGN" generate-key-pair --output-key-prefix "$KEY_DIR/cosign"
fi

has_namespace() { $KUBECTL get namespace "$1" > /dev/null 2>&1; }

if has_namespace kyverno; then
  $KUBECTL -n kyverno create configmap cosign-public-key --from-file=cosign.pub="$KEY_DIR/cosign.pub" --dry-run=client -o yaml \
    | $KUBECTL apply --server-side --force-conflicts -f -
else
  echo "警告: 名前空間 kyverno が無いので、公開鍵を登録しません(make kyverno の後に、もう一度実行してください)" >&2
fi

if has_namespace ci; then
  $KUBECTL -n ci create secret generic cosign-key \
    --from-file=cosign.key="$KEY_DIR/cosign.key" --from-file=cosign.password="$KEY_DIR/cosign.password" --dry-run=client -o yaml \
    | $KUBECTL apply --server-side --force-conflicts -f -
else
  echo "名前空間 ci が無いので、Tekton には登録しません(Tekton を使うときは、platform-pipelines の make install の後に、もう一度実行してください)"
fi

if [[ "${GITHUB:-true}" != "true" ]]; then
  echo "GITHUB=$GITHUB なので、GitHub には登録しません"
  exit 0
fi
OWNER="${OWNER:-$(gh repo view --json owner --jq .owner.login)}"
for repo in "${REPOS[@]}"; do
  echo "== ${OWNER}/${repo}"
  gh secret set COSIGN_PRIVATE_KEY --repo "$OWNER/$repo" < "$KEY_DIR/cosign.key"
  gh secret set COSIGN_PASSWORD --repo "$OWNER/$repo" < "$KEY_DIR/cosign.password"
done
