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

##@ GitOps(Ch4)

ARGOCD_MANIFEST := https://raw.githubusercontent.com/argoproj/argo-cd/$(ARGOCD_VERSION)/manifests/install.yaml
# Git のリポジトリの URL の共通部分。既定は、このリポジトリと同じ Owner(例: https://github.com/<owner>)
GIT_BASE ?= $(patsubst %/,%,$(dir $(shell git remote get-url origin 2>/dev/null)))
GITOPS_REPO_URL ?= $(GIT_BASE)/training-pfe-platform-gitops
GITOPS_REVISION ?= main
ENVIRONMENTS_REPO_URL ?= $(GIT_BASE)/training-pfe-loan-screening-environments
ENVIRONMENTS_REVISION ?= main
POLICIES_REPO_URL ?= $(GIT_BASE)/training-pfe-platform-policies
# 環境ごとの名前空間(Argo CD が作る)
ENVIRONMENTS := dev staging production

.PHONY: argocd
argocd: ## Argo CD を入れ、画面を Gateway(http://argocd.localhost:8080/)で公開する
	$(KUBECTL) create namespace argocd --dry-run=client -o yaml | $(KUBECTL) apply --server-side -f -
	$(KUBECTL) apply --server-side -n argocd -f $(ARGOCD_MANIFEST)
	@# 設定は別の field manager で入れる(install.yaml を入れ直しても消えないようにするため)
	$(KUBECTL) apply --server-side --field-manager=workshop -f cluster/argocd/
	@# 設定(argocd-cmd-params-cm)は起動のときに読むので、入れた後に作り直す
	$(KUBECTL) -n argocd rollout restart deployment/argocd-server deployment/argocd-repo-server deployment/argocd-applicationset-controller
	$(KUBECTL) -n argocd rollout restart statefulset/argocd-application-controller
	$(KUBECTL) -n argocd rollout status deployment -l app.kubernetes.io/part-of=argocd --timeout=300s
	$(KUBECTL) -n argocd rollout status statefulset -l app.kubernetes.io/part-of=argocd --timeout=300s

.PHONY: argocd-password
argocd-password: ## Argo CD の admin の初期パスワードを表示する
	@$(KUBECTL) -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo

.PHONY: gitops
gitops: ## root の Application を作り、platform-gitops と環境リポジトリを Argo CD に読ませる
	@# Crossplane が入っていれば(Ch5)、プラットフォームの API も Argo CD に入れさせる。
	@# 判定を自動にしているのは、Ch5 の後に make gitops を実行し直したときに、API(と、それを使うデータ)を消さないため
	@PLATFORM_APIS_ENABLED="$$($(KUBECTL) get crd configurations.pkg.crossplane.io > /dev/null 2>&1 && echo true || echo false)"; \
	  echo "プラットフォームの API(Crossplane): $$PLATFORM_APIS_ENABLED"; \
	  POLICIES_ENABLED="$$($(KUBECTL) get crd validatingpolicies.policies.kyverno.io > /dev/null 2>&1 && echo true || echo false)"; \
	  echo "ポリシー(Kyverno): $$POLICIES_ENABLED"; \
	  SIGNATURES_ENABLED="$$([ "$$POLICIES_ENABLED" = true ] && $(KUBECTL) -n kyverno get configmap cosign-public-key > /dev/null 2>&1 && echo true || echo false)"; \
	  echo "イメージの署名のルール: $$SIGNATURES_ENABLED"; \
	  GITOPS_REPO_URL='$(GITOPS_REPO_URL)' GITOPS_REVISION='$(GITOPS_REVISION)' \
	  ENVIRONMENTS_REPO_URL='$(ENVIRONMENTS_REPO_URL)' ENVIRONMENTS_REVISION='$(ENVIRONMENTS_REVISION)' \
	  APP_REGISTRY='$(APP_REGISTRY)' PLATFORM_APIS_ENABLED="$$PLATFORM_APIS_ENABLED" \
	  POLICIES_REPO_URL='$(POLICIES_REPO_URL)' POLICIES_ENABLED="$$POLICIES_ENABLED" SIGNATURES_ENABLED="$$SIGNATURES_ENABLED" \
	  bash scripts/gitops-root.sh | $(KUBECTL) apply --server-side -f -
	$(KUBECTL) -n argocd get applications

.PHONY: argocd-repo-creds
argocd-repo-creds: ## private のリポジトリを読むトークンを Argo CD に登録する(GIT_BASE で始まるリポジトリに使う。トークンは入力を求める)
	@KUBECTL='$(KUBECTL)' GIT_BASE='$(GIT_BASE)' bash scripts/argocd-repo-creds.sh

.PHONY: wait-environments
wait-environments: ## 3 つの環境の Application が Healthy になるまで待つ(1 つあたり最大 15 分)
	@for env in $(ENVIRONMENTS); do \
	  app=loan-screening-$$env; \
	  echo "== $$app"; \
	  timeout 300 bash -c "until $(KUBECTL) -n argocd get application $$app > /dev/null 2>&1; do sleep 5; done" \
	    || { echo "Application $$app ができません(make gitops を実行しましたか)" >&2; exit 1; }; \
	  $(KUBECTL) -n argocd wait application $$app --for=jsonpath='{.status.health.status}'=Healthy --timeout=900s; \
	done
	$(KUBECTL) -n argocd get applications

.PHONY: environments
environments: ## 環境ごとの Argo CD の状態と、動いているイメージを表示する
	@$(KUBECTL) -n argocd get applications -l app.kubernetes.io/part-of=loan-screening-application \
	  -o custom-columns='APPLICATION:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,CHART:.spec.sources[0].targetRevision'
	@for env in $(ENVIRONMENTS); do \
	  echo; echo "== loan-screening-$$env"; \
	  $(KUBECTL) -n loan-screening-$$env get deployment -l app.kubernetes.io/instance=loan \
	    -o custom-columns='DEPLOYMENT:.metadata.name,READY:.status.readyReplicas,IMAGE:.spec.template.spec.containers[0].image' 2>/dev/null || true; \
	  : "Argo Rollouts(Ch8)で動かしているもの"; \
	  $(KUBECTL) -n loan-screening-$$env get rollouts.argoproj.io -l app.kubernetes.io/instance=loan --no-headers --ignore-not-found \
	    -o custom-columns="ROLLOUT:.metadata.name,READY:.status.readyReplicas,IMAGE:.spec.template.spec.containers[0].image" 2>/dev/null || true; \
	done

##@ プラットフォーム API(Ch5)

CROSSPLANE_CHARTS := https://charts.crossplane.io/stable

.PHONY: crossplane
crossplane: ## Crossplane を入れる(プラットフォームの API は、make gitops の後に Argo CD が入れる)
	$(HELM) upgrade --install crossplane crossplane --repo $(CROSSPLANE_CHARTS) --version $(CROSSPLANE_VERSION:v%=%) \
	  --namespace crossplane-system --create-namespace -f cluster/crossplane/values.yaml --wait --timeout 5m
	$(KUBECTL) -n crossplane-system rollout status deployment --timeout=300s

.PHONY: platform-apis
platform-apis: ## プラットフォームの API(Configuration)、関数、Provider の状態を表示する
	@$(KUBECTL) get configurations.pkg.crossplane.io,functions.pkg.crossplane.io,providers.pkg.crossplane.io
	@echo
	@$(KUBECTL) get xrd

##@ 開発環境(Ch6)

DEV_PORTAL_URL ?= http://devportal.localhost:8080/

.PHONY: dev-environments
dev-environments: ## 開発環境(Environment)の一覧を表示する
	@$(KUBECTL) get environments.platform.example.com -A

.PHONY: dev-portal
dev-portal: ## 開発者ポータルの状態と URL を表示する
	@$(KUBECTL) -n dev-portal get deployment,pods
	@echo
	@echo "画面: $(DEV_PORTAL_URL)"

##@ アプリの実行基盤(Ch7)

DAPR_CHARTS := https://dapr.github.io/helm-charts/

.PHONY: dapr
dapr: ## Dapr(制御プレーン)を入れる。アプリで使うかどうかは、環境の values の dapr.enabled で決める
	$(HELM) upgrade --install dapr dapr --repo $(DAPR_CHARTS) --version $(DAPR_VERSION:v%=%) \
	  --namespace dapr-system --create-namespace -f cluster/dapr/values.yaml --wait --timeout 5m
	$(KUBECTL) -n dapr-system rollout status deployment --timeout=300s

.PHONY: dapr-status
dapr-status: ## Dapr の制御プレーンと、アプリが使う Component と Subscription を表示する
	@$(KUBECTL) -n dapr-system get pods
	@echo
	@$(KUBECTL) get components.dapr.io,subscriptions.dapr.io -A

##@ リリース戦略(Ch8)

ARGO_CHARTS := https://argoproj.github.io/argo-helm

.PHONY: rollouts
rollouts: ## Argo Rollouts(と Gateway API の plugin)を入れる。アプリで使うかどうかは、環境の values の rollout.enabled で決める
	$(HELM) upgrade --install argo-rollouts argo-rollouts --repo $(ARGO_CHARTS) --version $(ARGO_ROLLOUTS_CHART_VERSION) \
	  --namespace argo-rollouts --create-namespace -f cluster/argo-rollouts/values.yaml \
	  --set "controller.initContainers[0].image=ghcr.io/argoproj-labs/rollouts-plugin-trafficrouter-gatewayapi:$(ROLLOUTS_GATEWAY_API_PLUGIN_VERSION)" \
	  --wait --timeout 5m
	$(KUBECTL) -n argo-rollouts rollout status deployment --timeout=300s

.PHONY: traffic
traffic: ## ポータルに COUNT 回リクエストを送り、応答したバージョンを数える(例: make traffic BASE_URL=http://dev.localhost:8080 HEADER="x-canary: true")
	@BASE_URL="$(BASE_URL)" COUNT="$(COUNT)" HEADER="$(HEADER)" bash scripts/traffic.sh

KNATIVE_SERVING_RELEASE := https://github.com/knative/serving/releases/download/knative-$(KNATIVE_SERVING_VERSION)
KNATIVE_NET_GATEWAY_API_RELEASE := https://github.com/knative-extensions/net-gateway-api/releases/download/knative-$(KNATIVE_NET_GATEWAY_API_VERSION)
KNATIVE_APP_NAMESPACE := loan-knative
# make knative-app が使うバックエンドの環境
KNATIVE_APP_BACKENDS ?= loan-screening-dev

.PHONY: knative
knative: ## Knative Serving を入れる(入口は、共有の Gateway を Gateway API で使う)
	$(KUBECTL) apply --server-side -f $(KNATIVE_SERVING_RELEASE)/serving-crds.yaml
	$(KUBECTL) wait crd -l knative.dev/crd-install=true --for=condition=Established --timeout=120s
	@# --force-conflicts: Knative は、webhook の設定を起動した後に自分で書き換える。入れ直したときに、その項目の競合で失敗しないようにする
	$(KUBECTL) apply --server-side --force-conflicts -f $(KNATIVE_SERVING_RELEASE)/serving-core.yaml
	$(KUBECTL) apply --server-side --force-conflicts -f $(KNATIVE_NET_GATEWAY_API_RELEASE)/net-gateway-api.yaml
	$(KUBECTL) -n knative-serving rollout status deployment --timeout=300s
	$(KUBECTL) apply --server-side -f cluster/knative/gateway.yaml
	@# 設定は別の field manager で入れる(公式のマニフェストを入れ直しても消えないようにするため)
	$(KUBECTL) apply --server-side --field-manager=workshop --force-conflicts -f cluster/knative/config.yaml
	$(KUBECTL) -n knative-serving wait gateway/knative-local-gateway --for=condition=Programmed --timeout=180s

.PHONY: knative-app
knative-app: ## ポータルを Knative の Service として動かす(例: make knative-app TAG=sha-1234567)
	@test -n "$(TAG)" || { echo "TAG=<ポータルのイメージのタグ> を指定してください(make environments で確かめられます)" >&2; exit 1; }
	@IMAGE="$(APP_REGISTRY)/loan-portal-service:$(TAG)" NAMESPACE="$(KNATIVE_APP_NAMESPACE)" BACKENDS="$(KNATIVE_APP_BACKENDS)" \
	  bash scripts/knative-app.sh | $(KUBECTL) apply --server-side -f -
	$(KUBECTL) -n $(KNATIVE_APP_NAMESPACE) wait configuration.serving.knative.dev/loan-portal --for=condition=Ready --timeout=180s
	$(KUBECTL) -n $(KNATIVE_APP_NAMESPACE) wait ksvc/loan-portal --for=condition=Ready --timeout=180s
	$(KUBECTL) -n $(KNATIVE_APP_NAMESPACE) get ksvc,revision

.PHONY: undeploy-knative
undeploy-knative: ## Knative Serving と、make knative-app で動かしたものを消す
	@KUBECTL="$(KUBECTL)" bash scripts/undeploy-knative.sh $(KNATIVE_APP_NAMESPACE) cluster/knative/gateway.yaml \
	  $(KNATIVE_NET_GATEWAY_API_RELEASE)/net-gateway-api.yaml \
	  $(KNATIVE_SERVING_RELEASE)/serving-core.yaml $(KNATIVE_SERVING_RELEASE)/serving-crds.yaml

##@ 観測(Ch9)

PROMETHEUS_CHARTS := https://prometheus-community.github.io/helm-charts
OTEL_CHARTS := https://open-telemetry.github.io/opentelemetry-helm-charts

.PHONY: observability
observability: ## 監視スタック(Prometheus、Grafana、Jaeger、OpenTelemetry)を入れる
	@# --force-conflicts: make observability-stop で 0 台にしたものを、元の台数に戻すため
	$(HELM) upgrade --install monitoring kube-prometheus-stack --repo $(PROMETHEUS_CHARTS) --version $(KUBE_PROMETHEUS_STACK_CHART_VERSION) \
	  --namespace observability --create-namespace -f cluster/observability/kube-prometheus-stack-values.yaml --force-conflicts --wait --timeout 20m
	$(HELM) upgrade --install opentelemetry-operator opentelemetry-operator --repo $(OTEL_CHARTS) --version $(OTEL_OPERATOR_CHART_VERSION) \
	  --namespace observability -f cluster/observability/otel-operator-values.yaml --wait --timeout 5m
	sed 's/JAEGER_VERSION/$(JAEGER_VERSION)/' cluster/observability/jaeger.yaml | $(KUBECTL) apply --server-side --force-conflicts -f -
	$(KUBECTL) apply --server-side -f cluster/observability/otel.yaml -f cluster/observability/httproutes.yaml
	$(KUBECTL) -n observability create configmap loan-screening-dashboards --from-file=cluster/observability/dashboards/ --dry-run=client -o yaml \
	  | $(KUBECTL) label --local -f - grafana_dashboard=1 -o yaml | $(KUBECTL) apply --server-side -f -
	$(KUBECTL) -n observability rollout status deployment/jaeger --timeout=300s
	timeout 60 bash -c 'until $(KUBECTL) -n observability get deployment otel-collector > /dev/null 2>&1; do sleep 2; done'
	$(KUBECTL) -n observability rollout status deployment/otel-collector --timeout=300s

.PHONY: observability-stop
observability-stop: ## 監視スタックのうち、メモリを多く使うもの(Prometheus、Grafana、Jaeger)を止める。make observability で戻る
	$(KUBECTL) -n observability patch prometheus.monitoring.coreos.com monitoring-prometheus --type merge -p '{"spec":{"replicas":0}}'
	$(KUBECTL) -n observability scale deployment/monitoring-grafana deployment/jaeger --replicas=0

# DORA メトリクスに数えるイメージ(この文字列で始まるもの)
DORA_IMAGE_PREFIX ?= $(APP_REGISTRY)/loan-
DORA_REGISTRY_INSECURE ?= false

.PHONY: dora
dora: ## DORA メトリクスのサービスを入れ、Argo CD がデプロイを通知するようにする
	@test -n "$(DORA_METRICS_SERVICE_TAG)" || { echo "versions.env の DORA_METRICS_SERVICE_TAG に、dora-metrics-service のイメージのタグを入れてください" >&2; exit 1; }
	@# Broker(Ch9-3)があれば、イベントを Broker 経由でやり取りする。無ければ、Argo CD から直接受け取る
	@sink="$$($(KUBECTL) -n platform-events get broker.eventing.knative.dev platform > /dev/null 2>&1 && echo '$(EVENTS_BROKER_URL)' || true)"; \
	  echo "イベントの経路: $${sink:-Argo CD から直接}"; \
	  APP_REGISTRY='$(APP_REGISTRY)' TAG='$(DORA_METRICS_SERVICE_TAG)' IMAGE_PREFIX='$(DORA_IMAGE_PREFIX)' REGISTRY_INSECURE='$(DORA_REGISTRY_INSECURE)' EVENTS_SINK="$$sink" \
	    bash scripts/dora.sh | $(KUBECTL) apply --server-side -f -; \
	  $(KUBECTL) -n dora rollout status deployment/dora-metrics-service --timeout=300s; \
	  sed "s#http://dora-metrics-service.dora/events#$${sink:-&}#" cluster/dora/argocd-notifications.yaml \
	    | $(KUBECTL) apply --server-side --field-manager=workshop -f -

KNATIVE_EVENTING_RELEASE := https://github.com/knative/eventing/releases/download/knative-$(KNATIVE_EVENTING_VERSION)
EVENTS_BROKER_URL := http://broker-ingress.knative-eventing.svc.cluster.local/platform-events/platform

.PHONY: eventing
eventing: ## Knative Eventing と Broker を入れ、Argo CD と Tekton のイベントを Broker 経由にする(先に make dora)
	@$(KUBECTL) get namespace dora > /dev/null 2>&1 || { echo "先に make dora を実行してください(Ch9-2)" >&2; exit 1; }
	$(KUBECTL) apply --server-side -f $(KNATIVE_EVENTING_RELEASE)/eventing-crds.yaml
	$(KUBECTL) wait crd -l knative.dev/crd-install=true --for=condition=Established --timeout=120s
	@# --force-conflicts: make knative と同じ理由
	$(KUBECTL) apply --server-side --force-conflicts -f $(KNATIVE_EVENTING_RELEASE)/eventing-core.yaml
	$(KUBECTL) apply --server-side --force-conflicts -f $(KNATIVE_EVENTING_RELEASE)/in-memory-channel.yaml
	$(KUBECTL) apply --server-side --force-conflicts -f $(KNATIVE_EVENTING_RELEASE)/mt-channel-broker.yaml
	@# この教材で使わない機能は止めて、メモリを空ける
	$(KUBECTL) -n knative-eventing scale deployment/job-sink statefulset/request-reply --replicas=0
	$(KUBECTL) -n knative-eventing rollout status deployment --timeout=600s
	$(KUBECTL) apply --server-side -f cluster/eventing/broker.yaml
	$(KUBECTL) -n platform-events wait broker.eventing.knative.dev/platform --for=condition=Ready --timeout=180s
	$(KUBECTL) apply --server-side -f cluster/eventing/dora-trigger.yaml
	sed 's#EVENT_DISPLAY_IMAGE$$#$(KNATIVE_EVENT_DISPLAY_IMAGE)#' cluster/eventing/event-viewer.yaml | $(KUBECTL) apply --server-side -f -
	$(KUBECTL) -n platform-events rollout status deployment/event-viewer --timeout=300s
	$(KUBECTL) -n platform-events wait trigger.eventing.knative.dev --all --for=condition=Ready --timeout=180s
	@if $(KUBECTL) get namespace tekton-pipelines > /dev/null 2>&1; then \
	  $(KUBECTL) apply --server-side --field-manager=workshop -f cluster/eventing/tekton-events.yaml; \
	else \
	  echo "Tekton が入っていないので、Tekton のイベントは送りません(make tekton の後に、もう一度 make eventing を実行すると送ります)"; \
	fi
	$(MAKE) --no-print-directory dora

.PHONY: events
events: ## Broker に届いたイベントの一覧を表示する(時刻、種類、対象)
	@$(KUBECTL) -n platform-events logs deployment/event-viewer --tail=-1 | bash scripts/events.sh

.PHONY: undeploy-eventing
undeploy-eventing: ## Knative Eventing と Broker を消し、Argo CD のイベントを DORA のサービスに直接送るように戻す
	@KUBECTL="$(KUBECTL)" bash scripts/undeploy-eventing.sh \
	  $(KNATIVE_EVENTING_RELEASE)/mt-channel-broker.yaml $(KNATIVE_EVENTING_RELEASE)/in-memory-channel.yaml \
	  $(KNATIVE_EVENTING_RELEASE)/eventing-core.yaml $(KNATIVE_EVENTING_RELEASE)/eventing-crds.yaml
	@if $(KUBECTL) get namespace dora > /dev/null 2>&1; then $(MAKE) --no-print-directory dora; fi

##@ 開発者ポータル(Backstage)

BACKSTAGE_URL ?= http://backstage.localhost:8080
# カタログを読むリポジトリと、PR を出す環境リポジトリの Owner。既定は、このリポジトリと同じ Owner
GITHUB_OWNER ?= $(notdir $(GIT_BASE))

.PHONY: backstage
backstage: ## Backstage を入れる(http://backstage.localhost:8080/)
	@test -n "$(BACKSTAGE_TAG)" || { echo "versions.env の BACKSTAGE_TAG に、backstage-dev-portal のイメージのタグを入れてください" >&2; exit 1; }
	@APP_REGISTRY='$(APP_REGISTRY)' TAG='$(BACKSTAGE_TAG)' GITHUB_OWNER='$(GITHUB_OWNER)' BASE_URL='$(BACKSTAGE_URL)' \
	  bash scripts/backstage.sh | $(KUBECTL) apply --server-side -f -
	$(KUBECTL) -n backstage rollout status deployment/backstage --timeout=600s
	@echo
	@echo "画面: $(BACKSTAGE_URL)/"

.PHONY: backstage-token
backstage-token: ## Backstage が環境リポジトリに PR を出すためのトークンを登録する(入力を求める。先に make backstage)
	@KUBECTL='$(KUBECTL)' bash scripts/backstage-token.sh

.PHONY: undeploy-backstage
undeploy-backstage: ## Backstage と、登録したトークンを消す
	$(KUBECTL) delete namespace backstage --ignore-not-found

##@ ポリシーとサプライチェーン

KYVERNO_CHARTS := https://kyverno.github.io/kyverno

.PHONY: kyverno
kyverno: ## Kyverno を入れる(ルールは、make gitops の後に Argo CD が入れる)
	$(HELM) upgrade --install kyverno kyverno --repo $(KYVERNO_CHARTS) --version $(KYVERNO_CHART_VERSION) \
	  --namespace kyverno --create-namespace -f cluster/kyverno/values.yaml --wait --timeout 10m
	$(KUBECTL) -n kyverno rollout status deployment --timeout=300s

.PHONY: policy-report
policy-report: ## Kyverno の検査の結果のうち、違反しているものを表示する
	@$(KUBECTL) get policyreports.wgpolicyk8s.io -A -o go-template='{{range .items}}{{$$ns := .metadata.namespace}}{{$$scope := .scope}}{{range .results}}{{if ne .result "pass"}}{{printf "%s\t%s/%s\t%s\t%s\t%s\n" $$ns $$scope.kind $$scope.name .result .policy .message}}{{end}}{{end}}{{end}}' \
	  | sort | awk -F '\t' 'BEGIN { OFS = "  " } { $$1 = $$1; print; n++ } END { if (n == 0) print "違反はありません" }'

.PHONY: undeploy-kyverno
undeploy-kyverno: ## Kyverno とルールを消す
	$(KUBECTL) -n argocd delete application platform-policies platform-policies-signatures --ignore-not-found --wait=false
	$(HELM) uninstall kyverno --namespace kyverno --ignore-not-found --wait --timeout 5m
	$(KUBECTL) delete namespace kyverno --ignore-not-found

COSIGN := $(CURDIR)/bin/cosign-$(COSIGN_VERSION)
SIGNING_KEY_DIR := $(CURDIR)/.signing

.PHONY: signing-key
signing-key: $(COSIGN) ## イメージの署名の鍵を作り、GitHub、Tekton、Kyverno に登録する(GitHub に登録しないときは GITHUB=false)
	@KUBECTL='$(KUBECTL)' COSIGN='$(COSIGN)' KEY_DIR='$(SIGNING_KEY_DIR)' bash scripts/signing-key.sh

.PHONY: verify-image
verify-image: $(COSIGN) ## イメージの署名と SBOM を確かめる(例: make verify-image IMAGE=docker.io/<namespace>/loan-status-service:sha-1234567)
	@test -n "$(IMAGE)" || { echo "IMAGE=<イメージ> を指定してください" >&2; exit 1; }
	$(COSIGN) verify --key $(SIGNING_KEY_DIR)/cosign.pub --insecure-ignore-tlog=true $(COSIGN_ARGS) $(IMAGE) > /dev/null
	$(COSIGN) verify-attestation --type cyclonedx --key $(SIGNING_KEY_DIR)/cosign.pub --insecure-ignore-tlog=true $(COSIGN_ARGS) $(IMAGE) > /dev/null

$(COSIGN):
	mkdir -p $(dir $@)
	arch=$$(uname -m | sed -e 's/x86_64/amd64/' -e 's/aarch64/arm64/'); \
	  curl -fsSLo $@.tmp "https://github.com/sigstore/cosign/releases/download/$(COSIGN_VERSION)/cosign-$$(uname -s | tr '[:upper:]' '[:lower:]')-$$arch"
	chmod +x $@.tmp
	mv $@.tmp $@

SONARQUBE_URL := http://sonarqube.localhost:8080

.PHONY: sonarqube
sonarqube: ## SonarQube を入れ、CI が使うトークンを作る(http://sonarqube.localhost:8080/。メモリを約 2 GB 使う)
	@TAG='$(SONARQUBE_IMAGE_TAG)' bash scripts/sonarqube.sh | $(KUBECTL) apply --server-side -f -
	$(KUBECTL) -n sonarqube rollout status deployment/sonarqube --timeout=900s
	@KUBECTL='$(KUBECTL)' SONARQUBE_URL='$(SONARQUBE_URL)' bash scripts/sonarqube-setup.sh
	@echo
	@echo "画面: $(SONARQUBE_URL)/(ユーザー名は admin。パスワードは make sonarqube-password)"

.PHONY: sonarqube-password
sonarqube-password: ## SonarQube の admin のパスワードを表示する
	@$(KUBECTL) -n sonarqube get secret sonarqube-admin -o jsonpath='{.data.password}' | base64 -d; echo

.PHONY: undeploy-sonarqube
undeploy-sonarqube: ## SonarQube と、CI に渡したトークンを消す(解析の結果も消える)
	$(KUBECTL) delete namespace sonarqube --ignore-not-found
	$(KUBECTL) -n ci delete secret sonarqube --ignore-not-found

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
# traffic で送る回数と、付けるヘッダー
COUNT ?= 100
HEADER ?=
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
