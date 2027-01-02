#!/usr/bin/env bash
# make sonarqube が使う。SonarQube(Community Build)のマニフェストを、標準出力に書く。
#   TAG   イメージのタグ(versions.env の SONARQUBE_IMAGE_TAG)
set -euo pipefail

: "${TAG:?}"

cat <<YAML
apiVersion: v1
kind: Namespace
metadata:
  name: sonarqube
---
# 解析の結果と設定の保存先。組み込みのデータベース(H2)を使うので、本番では使わない(PostgreSQL にする)
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: sonarqube-data
  namespace: sonarqube
spec:
  accessModes: [ReadWriteOnce]
  resources:
    requests: { storage: 5Gi }
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: sonarqube
  namespace: sonarqube
  labels: { app.kubernetes.io/name: sonarqube }
spec:
  replicas: 1
  # データのファイルを開けるのは 1 台だけ。更新のときも、古い Pod を止めてから新しい Pod を動かす
  strategy: { type: Recreate }
  selector:
    matchLabels: { app.kubernetes.io/name: sonarqube }
  template:
    metadata:
      labels: { app.kubernetes.io/name: sonarqube }
    spec:
      automountServiceAccountToken: false
      enableServiceLinks: false
      securityContext:
        runAsNonRoot: true
        runAsUser: 1000
        fsGroup: 1000
        seccompProfile: { type: RuntimeDefault }
      containers:
        - name: sonarqube
          image: docker.io/library/sonarqube:${TAG}
          ports:
            - { name: http, containerPort: 9000 }
          env:
            # 3 つの Java のプロセス(画面と API、解析の結果の取り込み、検索)のメモリを、勉強会用に絞る
            - { name: SONAR_WEB_JAVAOPTS, value: "-Xms128m -Xmx512m" }
            - { name: SONAR_CE_JAVAOPTS, value: "-Xms128m -Xmx512m" }
            - { name: SONAR_SEARCH_JAVAOPTS, value: "-Xms512m -Xmx512m" }
            # 検索(Elasticsearch)は、起動のときにノードのカーネルの設定(vm.max_map_count)を調べる。
            # 勉強会では、ノードの設定を変えずに、この検査を省く
            - { name: SONAR_ES_BOOTSTRAP_CHECKS_DISABLE, value: "true" }
            - { name: SONAR_TELEMETRY_ENABLE, value: "false" }
          resources:
            requests: { cpu: 100m, memory: 1536Mi }
            limits: { memory: 3Gi }
          securityContext:
            allowPrivilegeEscalation: false
            capabilities: { drop: [ALL] }
          # 最初の起動では、データベースを作るので時間がかかる
          startupProbe:
            httpGet: { path: /api/system/status, port: http }
            periodSeconds: 10
            failureThreshold: 60
          livenessProbe:
            httpGet: { path: /api/system/status, port: http }
            periodSeconds: 30
            timeoutSeconds: 10
            failureThreshold: 6
          volumeMounts:
            - { name: data, mountPath: /opt/sonarqube/data }
      volumes:
        - name: data
          persistentVolumeClaim: { claimName: sonarqube-data }
---
apiVersion: v1
kind: Service
metadata:
  name: sonarqube
  namespace: sonarqube
spec:
  selector: { app.kubernetes.io/name: sonarqube }
  ports:
    - { name: http, port: 9000, targetPort: http }
---
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: sonarqube
  namespace: sonarqube
spec:
  parentRefs: [{ name: shared, namespace: gateway-system }]
  hostnames: [sonarqube.localhost]
  rules:
    - backendRefs: [{ name: sonarqube, port: 9000 }]
YAML
