#!/usr/bin/env bash
#
# GitHub Actions の CI がイメージ、Helm chart、Crossplane のパッケージを push できるように、
# 各リポジトリに変数とシークレットを登録する。何度実行してもよい(上書きする)。
#
# 使い方:
#   bash scripts/setup-ci.sh
#   (レジストリのアクセストークンの入力を求める。画面やシェルの履歴には残らない)
#
# 環境変数:
#   OWNER               対象のユーザーまたは Organization(既定: このリポジトリの Owner)
#   REGISTRY_USERNAME   レジストリのユーザー名(既定: versions.env の IMAGE_NAMESPACE)
#
# push 先(IMAGE_REGISTRY、IMAGE_NAMESPACE)は versions.env の値を使う。
set -euo pipefail

cd "$(dirname "$0")/.."
# shellcheck source=../versions.env
source versions.env

OWNER="${OWNER:-$(gh repo view --json owner --jq .owner.login)}"
REGISTRY_USERNAME="${REGISTRY_USERNAME:-$IMAGE_NAMESPACE}"

REPOS=(
  training-pfe-loan-application-service
  training-pfe-loan-status-service
  training-pfe-loan-notification-service
  training-pfe-loan-portal-service
  training-pfe-bespoke-dev-portal-service
  training-pfe-dora-metrics-service
  training-pfe-backstage-dev-portal
  training-pfe-helm-loan-screening-application
  # Crossplane の Configuration パッケージ(Ch5)
  training-pfe-platform-apis
)

echo "対象:   ${OWNER} の ${#REPOS[@]} リポジトリ"
echo "push 先: ${IMAGE_REGISTRY}/${IMAGE_NAMESPACE}(ユーザー名: ${REGISTRY_USERNAME})"
read -rsp "レジストリのアクセストークン: " token
echo
if [[ -z "$token" ]]; then
  echo "アクセストークンが空です" >&2
  exit 1
fi

for repo in "${REPOS[@]}"; do
  echo "== ${OWNER}/${repo}"
  gh variable set IMAGE_REGISTRY --repo "$OWNER/$repo" --body "$IMAGE_REGISTRY"
  gh variable set IMAGE_NAMESPACE --repo "$OWNER/$repo" --body "$IMAGE_NAMESPACE"
  gh variable set REGISTRY_USERNAME --repo "$OWNER/$repo" --body "$REGISTRY_USERNAME"
  printf '%s' "$token" | gh secret set REGISTRY_PASSWORD --repo "$OWNER/$repo"
done

# 環境リポジトリは push しないので、イメージの取得元の変数だけを登録する(make policy が使う)
repo=training-pfe-loan-screening-environments
echo "== ${OWNER}/${repo}(変数だけ)"
gh variable set IMAGE_REGISTRY --repo "$OWNER/$repo" --body "$IMAGE_REGISTRY"
gh variable set IMAGE_NAMESPACE --repo "$OWNER/$repo" --body "$IMAGE_NAMESPACE"
