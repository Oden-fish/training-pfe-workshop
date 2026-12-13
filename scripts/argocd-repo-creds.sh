#!/usr/bin/env bash
# make argocd-repo-creds が使う。private のリポジトリを Argo CD が読めるように、認証情報を登録する。
#
# GIT_BASE(例: https://github.com/<owner>)で始まるすべてのリポジトリに使う認証情報(credential template)を、
# Secret として argocd の名前空間に入れる。トークンは標準入力で受け取る
# (コマンドの引数に書くと、シェルの履歴やプロセスの一覧に残るため)。
set -euo pipefail

: "${KUBECTL:?}" "${GIT_BASE:?}"

if [[ -t 0 ]]; then
  read -rsp "リポジトリを読むトークン: " token
  echo >&2
else
  read -r token
fi
if [[ -z "$token" ]]; then
  echo "トークンが空です" >&2
  exit 1
fi

# GitHub の HTTPS では、トークンをパスワードとして使う(ユーザー名は空でなければ何でもよい)
printf '%s' "$token" \
  | $KUBECTL -n argocd create secret generic git-repo-creds \
    --from-literal=type=git --from-literal=url="$GIT_BASE" --from-literal=username=x-access-token \
    --from-file=password=/dev/stdin --dry-run=client -o yaml \
  | $KUBECTL label --local -f - argocd.argoproj.io/secret-type=repo-creds -o yaml \
  | $KUBECTL apply --server-side --force-conflicts -f -
