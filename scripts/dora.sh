#!/usr/bin/env bash
# make dora が使う。DORA メトリクスのサービスのマニフェストを、標準出力に書く。
#   APP_REGISTRY       イメージの取得元(例: docker.io/<namespace>)
#   TAG                dora-metrics-service のイメージのタグ
#   IMAGE_PREFIX       デプロイとして数えるイメージ(この文字列で始まるもの)
#   EVENTS_SINK        記録を CDEvents にして送る先(Ch9-3 の Broker)。空のときは送らない
#   REGISTRY_INSECURE  true のときは、HTTP のレジストリからもイメージの情報を読む
set -euo pipefail

: "${APP_REGISTRY:?}" "${TAG:?}" "${IMAGE_PREFIX:?}"

cat <<YAML
apiVersion: v1
kind: Namespace
metadata:
  name: dora
---
# デプロイと CI の実行の記録(JSON Lines)の保存先
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: dora-metrics-data
  namespace: dora
spec:
  accessModes: [ReadWriteOnce]
  resources:
    requests: { storage: 100Mi }
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: dora-metrics-service
  namespace: dora
  labels: { app.kubernetes.io/name: dora-metrics-service }
spec:
  # 記録のファイルに書くのは 1 台だけ。更新のときも、古い Pod を止めてから新しい Pod を動かす
  replicas: 1
  strategy: { type: Recreate }
  selector:
    matchLabels: { app.kubernetes.io/name: dora-metrics-service }
  template:
    metadata:
      labels: { app.kubernetes.io/name: dora-metrics-service }
    spec:
      automountServiceAccountToken: false
      enableServiceLinks: false
      securityContext:
        runAsNonRoot: true
        runAsUser: 65532
        fsGroup: 65532
        seccompProfile: { type: RuntimeDefault }
      containers:
        - name: app
          image: ${APP_REGISTRY}/dora-metrics-service:${TAG}
          ports:
            - { name: http, containerPort: 8085 }
          env:
            - { name: DORA_DATA_FILE, value: /data/deployments.jsonl }
            - { name: DORA_PIPELINE_RUNS_FILE, value: /data/pipelineruns.jsonl }
            - { name: DORA_EVENTS_SINK, value: "${EVENTS_SINK:-}" }
            - { name: DORA_IMAGE_PREFIX, value: "${IMAGE_PREFIX}" }
            - { name: DORA_REGISTRY_INSECURE, value: "${REGISTRY_INSECURE:-false}" }
          livenessProbe:
            httpGet: { path: /healthz, port: http }
          readinessProbe:
            httpGet: { path: /healthz, port: http }
          resources:
            requests: { cpu: 10m, memory: 32Mi }
            limits: { memory: 128Mi }
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities: { drop: [ALL] }
          volumeMounts:
            - { name: data, mountPath: /data }
      volumes:
        - name: data
          persistentVolumeClaim: { claimName: dora-metrics-data }
---
apiVersion: v1
kind: Service
metadata:
  name: dora-metrics-service
  namespace: dora
  labels: { app.kubernetes.io/name: dora-metrics-service }
spec:
  selector: { app.kubernetes.io/name: dora-metrics-service }
  ports:
    - { name: http, port: 80, targetPort: http }
---
# Prometheus が GET /metrics を読む
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: dora-metrics-service
  namespace: dora
spec:
  selector:
    matchLabels: { app.kubernetes.io/name: dora-metrics-service }
  endpoints:
    - port: http
      interval: 30s
      # 集計の環境とサービスの名前(environment、service)を、Prometheus が付けるラベルで上書きさせない
      honorLabels: true
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: dora-metrics-service
  namespace: dora
spec:
  parentRefs: [{ name: shared, namespace: gateway-system }]
  hostnames: [dora.localhost]
  rules:
    # 見るだけ。イベント(POST /events)は、クラスターの中からだけ受け取る
    - matches: [{ method: GET }]
      backendRefs: [{ name: dora-metrics-service, port: 80 }]
YAML
