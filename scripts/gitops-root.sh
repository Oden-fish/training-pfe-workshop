#!/usr/bin/env bash
# make gitops が使う。root の Application(platform)を、環境変数の値を入れて標準出力に書く。
#
# root の Application は training-pfe-platform-gitops の bootstrap/ を指し、そこから先(AppProject と
# 環境の ApplicationSet)は Git で管理する。Owner やレジストリのパスはリポジトリに書かず、ここで渡す。
set -euo pipefail

: "${GITOPS_REPO_URL:?}" "${GITOPS_REVISION:?}" "${ENVIRONMENTS_REPO_URL:?}" "${ENVIRONMENTS_REVISION:?}" "${APP_REGISTRY:?}"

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
  destination:
    server: https://kubernetes.default.svc
    namespace: argocd
  syncPolicy:
    automated:
      prune: true
      selfHeal: true
YAML
