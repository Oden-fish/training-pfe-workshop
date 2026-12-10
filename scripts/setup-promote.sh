#!/usr/bin/env bash
#
# GitHub Actions の CI が、環境リポジトリ(training-pfe-loan-screening-environments)に PR を出せるように、
# 4 つのサービスと chart のリポジトリに、変数とシークレットを登録する。何度実行してもよい(上書きする)。
#
# 使い方:
#   bash scripts/setup-promote.sh
#   (環境リポジトリのトークンの入力を求める。画面やシェルの履歴には残らない)
#
# 環境変数:
#   OWNER      対象のユーザーまたは Organization(既定: このリポジトリの Owner)
#   ENV_REPO   環境リポジトリ(既定: <OWNER>/training-pfe-loan-screening-environments)
#
# トークンは、環境リポジトリだけを対象にした fine-grained personal access token
# (権限: Contents と Pull requests の Read and write)。作り方は docs/ch4/04-release-flow.md を参照。
set -euo pipefail

cd "$(dirname "$0")/.."

OWNER="${OWNER:-$(gh repo view --json owner --jq .owner.login)}"
ENV_REPO="${ENV_REPO:-$OWNER/training-pfe-loan-screening-environments}"

REPOS=(
  training-pfe-loan-application-service
  training-pfe-loan-status-service
  training-pfe-loan-notification-service
  training-pfe-loan-portal-service
  training-pfe-helm-loan-screening-application
)

echo "対象:           ${OWNER} の ${#REPOS[@]} リポジトリ"
echo "環境リポジトリ: ${ENV_REPO}"
read -rsp "環境リポジトリのトークン: " token
echo
if [[ -z "$token" ]]; then
  echo "トークンが空です" >&2
  exit 1
fi

for repo in "${REPOS[@]}"; do
  echo "== ${OWNER}/${repo}"
  gh variable set ENV_REPO --repo "$OWNER/$repo" --body "$ENV_REPO"
  printf '%s' "$token" | gh secret set ENV_REPO_TOKEN --repo "$OWNER/$repo"
done
