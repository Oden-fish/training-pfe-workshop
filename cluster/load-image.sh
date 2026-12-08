#!/usr/bin/env bash
# Docker にあるイメージのうち、ノードの CPU 用のものだけを KinD のノードに入れる。
# 使い方: load-image.sh <ノードのコンテナ名> <イメージ>...
set -euo pipefail

node="$1"
shift

platform="linux/$(docker version --format '{{.Server.Arch}}')"
for image in "$@"; do
  echo "==> ${image}(${platform})"
  docker save --platform "${platform}" "${image}" \
    | docker exec -i "${node}" ctr --namespace=k8s.io images import --platform "${platform}" --snapshotter=overlayfs -
done
