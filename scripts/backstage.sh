#!/usr/bin/env bash
# make backstage が使う。Backstage のマニフェストを、標準出力に書く。
#   APP_REGISTRY   イメージの取得元(例: docker.io/<namespace>)
#   TAG            backstage-dev-portal のイメージのタグ
#   GITHUB_OWNER   カタログを読むリポジトリと、PR を出す環境リポジトリの Owner
#   BASE_URL       ブラウザーで開く URL
set -euo pipefail

: "${APP_REGISTRY:?}" "${TAG:?}" "${GITHUB_OWNER:?}" "${BASE_URL:?}"

cat <<YAML
apiVersion: v1
kind: Namespace
metadata:
  name: backstage
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: backstage
  namespace: backstage
  labels: { app.kubernetes.io/name: backstage }
spec:
  # データをメモリに置いているので、2 台にすると、台ごとに内容が変わってしまう
  replicas: 1
  strategy: { type: Recreate }
  selector:
    matchLabels: { app.kubernetes.io/name: backstage }
  template:
    metadata:
      labels: { app.kubernetes.io/name: backstage }
    spec:
      automountServiceAccountToken: false
      enableServiceLinks: false
      securityContext:
        runAsNonRoot: true
        runAsUser: 1000
        seccompProfile: { type: RuntimeDefault }
      containers:
        - name: app
          image: ${APP_REGISTRY}/backstage-dev-portal:${TAG}
          ports:
            - { name: http, containerPort: 7007 }
          env:
            - { name: BACKSTAGE_BASE_URL, value: "${BASE_URL}" }
            - { name: GITHUB_OWNER, value: "${GITHUB_OWNER}" }
            # 環境リポジトリに PR を出すトークン(make backstage-token)。無くても、カタログは使える
            - name: GITHUB_TOKEN
              valueFrom:
                secretKeyRef: { name: github-token, key: token, optional: true }
          # 起動に時間がかかるので、起動し終わるまでは livenessProbe で再起動させない(最大 5 分)
          startupProbe:
            httpGet: { path: /.backstage/health/v1/readiness, port: http }
            periodSeconds: 5
            failureThreshold: 60
          livenessProbe:
            httpGet: { path: /.backstage/health/v1/liveness, port: http }
            timeoutSeconds: 5
          readinessProbe:
            httpGet: { path: /.backstage/health/v1/readiness, port: http }
            timeoutSeconds: 5
          resources:
            requests: { cpu: 50m, memory: 384Mi }
            limits: { memory: 1Gi }
          securityContext:
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities: { drop: [ALL] }
          volumeMounts:
            # テンプレートの作業用のディレクトリ
            - { name: tmp, mountPath: /tmp }
      volumes:
        - name: tmp
          emptyDir: {}
---
apiVersion: v1
kind: Service
metadata:
  name: backstage
  namespace: backstage
  labels: { app.kubernetes.io/name: backstage }
spec:
  selector: { app.kubernetes.io/name: backstage }
  ports:
    - { name: http, port: 80, targetPort: http }
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: backstage
  namespace: backstage
spec:
  parentRefs: [{ name: shared, namespace: gateway-system }]
  hostnames: [backstage.localhost]
  rules:
    - backendRefs: [{ name: backstage, port: 80 }]
YAML
