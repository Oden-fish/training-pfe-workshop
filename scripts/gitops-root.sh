#!/usr/bin/env bash
# make gitops が使う。root の Application(platform)を、環境変数の値を入れて標準出力に書く。
#
# root の Application は training-pfe-platform-gitops の bootstrap/ を指し、そこから先(AppProject と
# 環境の ApplicationSet、Ch5 からはプラットフォームの API)は Git で管理する。Owner やレジストリのパスは
# リポジトリに書かず、ここで渡す。
set -euo pipefail

: "${GITOPS_REPO_URL:?}" "${GITOPS_REVISION:?}" "${ENVIRONMENTS_REPO_URL:?}" "${ENVIRONMENTS_REVISION:?}" "${APP_REGISTRY:?}"
# Crossplane が入っているか(make gitops が調べる)
PLATFORM_APIS_ENABLED="${PLATFORM_APIS_ENABLED:-false}"
# Kyverno が入っているか(make gitops が調べる)と、ルールのリポジトリ
POLICIES_ENABLED="${POLICIES_ENABLED:-false}"
POLICIES_REPO_URL="${POLICIES_REPO_URL:-}"
# イメージの署名の公開鍵があるか(make gitops が調べる)
SIGNATURES_ENABLED="${SIGNATURES_ENABLED:-false}"

cat <<YAML
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: platform
  namespace: argocd
spec:
  project: default
  source:
    repoURL: ${GITOPS_REPO_URL}
    targetRevision: ${GITOPS_REVISION}
    path: bootstrap
    helm:
      valuesObject:
        loanScreening:
          environmentsRepoURL: ${ENVIRONMENTS_REPO_URL}
          revision: ${ENVIRONMENTS_REVISION}
          registry: ${APP_REGISTRY}
        # プラットフォームの API(training-pfe-platform-apis の Configuration パッケージ)。バージョンは platform-gitops で決める
        platformApis:
          enabled: ${PLATFORM_APIS_ENABLED}
          registry: ${APP_REGISTRY}
        # Kyverno のルール(training-pfe-platform-policies)。バージョンと、止めるかどうかは platform-gitops で決める
        policies:
          enabled: ${POLICIES_ENABLED}
          repoURL: ${POLICIES_REPO_URL}
          # イメージの署名のルール。公開鍵(make signing-key)があるときだけ入れる
          signatures:
            enabled: ${SIGNATURES_ENABLED}
  destination:
    server: https://kubernetes.default.svc
    namespace: argocd
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
    # Crossplane の Provider や Configuration が入るまでは、それが足すリソースの種類(CRD)がまだ無く、
    # 最初の同期が失敗することがある。間を空けて試し直す
    retry:
      limit: 10
      backoff:
        duration: 30s
        factor: 2
        maxDuration: 5m
YAML
