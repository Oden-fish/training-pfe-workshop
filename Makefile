# クラスターの作成と、プラットフォームの部品のインストール。手順は docs/ch2/ を参照。
SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.DEFAULT_GOAL := help

include versions.env

CLUSTER_NAME ?= pfe
CONTEXT := kind-$(CLUSTER_NAME)
# 別のクラスターを誤って操作しないように、接続先を常に指定する
KUBECTL := kubectl --context $(CONTEXT)
HELM := helm --kube-context $(CONTEXT)

.PHONY: help
help: ## ターゲットの一覧を表示する
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z0-9_-]+:.*##/ { printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2 } /^##@/ { printf "\n%s\n", substr($$0, 5) }' $(MAKEFILE_LIST)

##@ クラスター(KinD)

.PHONY: cluster-up
cluster-up: ## KinD のクラスターを作る(すでにあれば何もしない)
	@if kind get clusters 2>/dev/null | grep -qx '$(CLUSTER_NAME)'; then \
	  echo "クラスター $(CLUSTER_NAME) はすでにあります"; \
	else \
	  kind create cluster --name $(CLUSTER_NAME) --image $(KIND_NODE_IMAGE) --config cluster/kind.yaml --wait 180s; \
	fi
	$(KUBECTL) get nodes -o wide

.PHONY: cluster-down
cluster-down: ## KinD のクラスターを消す(データも消える)
	kind delete cluster --name $(CLUSTER_NAME)

.PHONY: load-image
load-image: ## サーバーの Docker にあるイメージをクラスターに入れる(例: make load-image IMAGE=loan-status-service:dev)
	@test -n "$(IMAGE)" || { echo "IMAGE=<イメージ> を指定してください" >&2; exit 1; }
	kind load docker-image --name $(CLUSTER_NAME) $(IMAGE)
