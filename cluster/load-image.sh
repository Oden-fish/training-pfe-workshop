#!/usr/bin/env bash
# イメージのうち、ノードの CPU 用のものだけを KinD のノードに入れる。
# サーバーの Docker に無いイメージは、先に pull する。
# 使い方: load-image.sh <ノードのコンテナ名> <イメージ>...
set -euo pipefail

node="$1"
shift

platform="linux/$(docker version --format '{{.Server.Arch}}')"
for image in "$@"; do
  echo "==> ${image}(${platform})"
  if ! docker image inspect "${image}" > /dev/null 2>&1; then
    docker pull --platform "${platform}" "${image}"
  fi
  docker save --platform "${platform}" "${image}" \
    | docker exec -i "${node}" ctr --namespace=k8s.io images import --platform "${platform}" --snapshotter=overlayfs -
done
