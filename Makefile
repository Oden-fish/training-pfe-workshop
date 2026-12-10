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
# kind load docker-image の代わり。レジストリから pull したイメージは、kind load では
# 「content digest ... not found」で失敗する(手元に無い、ほかの CPU 用のイメージも入れようとするため)
KIND_LOAD := bash cluster/load-image.sh $(CLUSTER_NAME)-control-plane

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
load-image: ## イメージをクラスターに入れる。サーバーの Docker に無ければ pull する(例: make load-image IMAGE=loan-status-service:dev)
	@test -n "$(IMAGE)" || { echo "IMAGE=<イメージ> を指定してください(空白区切りで複数指定できます)" >&2; exit 1; }
	$(KIND_LOAD) $(IMAGE)

##@ プラットフォームの部品

ISTIO_CHARTS := https://blob.istio.io/istio-release/charts

.PHONY: gateway
gateway: ## Gateway API の CRD、Istio(ambient)、共有の Gateway を入れる
	$(KUBECTL) apply --server-side -f https://github.com/kubernetes-sigs/gateway-api/releases/download/$(GATEWAY_API_VERSION)/standard-install.yaml
	$(HELM) upgrade --install istio-base base --repo $(ISTIO_CHARTS) --version $(ISTIO_VERSION) \
	  --namespace istio-system --create-namespace --set defaultRevision=default --wait
	$(HELM) upgrade --install istiod istiod --repo $(ISTIO_CHARTS) --version $(ISTIO_VERSION) \
	  --namespace istio-system -f cluster/gateway/istiod-values.yaml --wait --timeout 5m
	$(HELM) upgrade --install istio-cni cni --repo $(ISTIO_CHARTS) --version $(ISTIO_VERSION) \
	  --namespace istio-system -f cluster/gateway/istio-cni-values.yaml --wait --timeout 5m
	$(HELM) upgrade --install ztunnel ztunnel --repo $(ISTIO_CHARTS) --version $(ISTIO_VERSION) \
	  --namespace istio-system -f cluster/gateway/ztunnel-values.yaml --wait --timeout 5m
	$(KUBECTL) apply -f cluster/gateway/gateway.yaml
	$(KUBECTL) -n gateway-system wait gateway/shared --for=condition=Programmed --timeout=180s
	$(KUBECTL) -n gateway-system rollout status deployment/shared-istio --timeout=180s

.PHONY: data-operators
data-operators: ## データサービスのオペレーター(CloudNativePG、Strimzi)を入れる
	$(KUBECTL) apply --server-side -f https://github.com/cloudnative-pg/cloudnative-pg/releases/download/$(CNPG_VERSION)/cnpg-$(CNPG_VERSION:v%=%).yaml
	$(KUBECTL) -n cnpg-system rollout status deployment/cnpg-controller-manager --timeout=300s
	$(HELM) upgrade --install strimzi oci://quay.io/strimzi-helm/strimzi-kafka-operator --version $(STRIMZI_VERSION) \
	  --namespace strimzi-system --create-namespace -f cluster/data-operators/strimzi-values.yaml --wait --timeout 5m

.PHONY: platform
platform: cluster-up gateway data-operators ## 上の 3 つをまとめて実行する(クラスター、Gateway、オペレーター)

TEKTON_RELEASES := https://infra.tekton.dev/tekton-releases

.PHONY: tekton
tekton: ## Tekton(Pipelines と Dashboard)を入れる
	$(KUBECTL) apply --server-side -f $(TEKTON_RELEASES)/pipeline/previous/$(TEKTON_PIPELINES_VERSION)/release.yaml
	$(KUBECTL) apply --server-side -f $(TEKTON_RELEASES)/dashboard/previous/$(TEKTON_DASHBOARD_VERSION)/release.yaml
	$(KUBECTL) -n tekton-pipelines wait deployment --all --for=condition=Available --timeout=300s
	$(KUBECTL) -n tekton-pipelines-resolvers wait deployment --all --for=condition=Available --timeout=300s

##@ 与信審査アプリ(Ch2-4)

APP_RELEASE := loan
APP_NAMESPACE := loan-screening
# サービスのイメージと chart の取得元。既定は CI の push 先(versions.env)
APP_REGISTRY ?= $(IMAGE_REGISTRY)/$(IMAGE_NAMESPACE)
APP_CHART ?= oci://$(APP_REGISTRY)/loan-screening-application
APP_CHART_VERSION ?= $(LOAN_SCREENING_CHART_VERSION)
# helm に渡す追加の引数(例: HELM_ARGS="--set services.status.tag=dev")
HELM_ARGS ?=
BASE_URL ?= http://localhost:8080
# load-dev-images の対象
SERVICES ?= loan-application-service loan-status-service loan-notification-service loan-portal-service

.PHONY: deploy-app
deploy-app: ## アプリを、レジストリの chart とイメージでインストールし、動くまで待つ
	@# 名前空間を先に作り、サービスメッシュ(Istio の ambient)に入れる
	$(KUBECTL) create namespace $(APP_NAMESPACE) --dry-run=client -o yaml | $(KUBECTL) apply --server-side -f -
	$(KUBECTL) label namespace $(APP_NAMESPACE) istio.io/dataplane-mode=ambient --overwrite
	$(HELM) upgrade --install $(APP_RELEASE) $(APP_CHART) --version $(APP_CHART_VERSION) \
	  --namespace $(APP_NAMESPACE) --set image.registry=$(APP_REGISTRY) $(HELM_ARGS)
	$(KUBECTL) -n $(APP_NAMESPACE) wait kafka/loan-kafka cluster.postgresql.cnpg.io/loan-postgresql --for=condition=Ready --timeout=600s
	@# 更新のときも、新しい Pod が動くまで待つ(condition=Available は古い Pod が動いていれば成り立つ)
	$(KUBECTL) -n $(APP_NAMESPACE) rollout status deployment -l app.kubernetes.io/instance=$(APP_RELEASE) --timeout=600s
	$(HELM) list --namespace $(APP_NAMESPACE)

.PHONY: smoke
smoke: ## ポータルからイベントを送り、status と notification に届くことを確認する
	BASE_URL=$(BASE_URL) bash scripts/smoke.sh

.PHONY: undeploy-app
undeploy-app: ## アプリをアンインストールする(データも消える)
	$(HELM) uninstall $(APP_RELEASE) --namespace $(APP_NAMESPACE) --wait
	$(KUBECTL) delete namespace $(APP_NAMESPACE)

# 手元で作ったイメージに、レジストリのイメージと同じ名前(タグは dev)を付けて入れる。
# chart の image.registry を変えずに、タグだけで差し替えられるようにするため。
# ko がローカルに作るイメージ(notification)の名前には ko.local/ が付く
.PHONY: load-dev-images
load-dev-images: ## 各リポジトリで make image IMAGE_TAG=dev したイメージをクラスターに入れる(例: make load-dev-images SERVICES=loan-status-service)
	for s in $(SERVICES); do \
	  src="$$s:dev"; docker image inspect "$$src" > /dev/null 2>&1 || src="ko.local/$$s:dev"; \
	  docker tag "$$src" "$(APP_REGISTRY)/$$s:dev"; \
	done
	$(KIND_LOAD) $(foreach s,$(SERVICES),$(APP_REGISTRY)/$(s):dev)
