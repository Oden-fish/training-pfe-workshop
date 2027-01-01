#!/usr/bin/env bash
# make knative-app が使う。portal を Knative の Service として動かすマニフェストを、標準出力に書く。
#   IMAGE      portal のイメージ(タグを含む)
#   NAMESPACE  動かす名前空間
#   BACKENDS   使うバックエンドの名前空間(例: loan-screening-dev)
#
# spec.traffic(振り分け)は書かない。手順の中で kubectl patch で変えたものを、上書きしないようにするため
set -euo pipefail

: "${IMAGE:?}" "${NAMESPACE:?}" "${BACKENDS:?}"
tag="${IMAGE##*:}"
# リビジョンの名前に使えるのは、小文字、数字、ハイフンだけ
revision="$(tr 'A-Z._' 'a-z--' <<< "$tag")"

cat <<YAML
apiVersion: v1
kind: Namespace
metadata:
  name: ${NAMESPACE}
---
apiVersion: serving.knative.dev/v1
kind: Service
metadata:
  name: loan-portal
  namespace: ${NAMESPACE}
spec:
  template:
    metadata:
      # イメージや設定を変えるたびに、新しいリビジョンができる。名前を付けておくと、振り分けで指定しやすい
      name: loan-portal-${revision}
      annotations:
        # リクエストが無いとき、0 台まで減らすのを待つ時間(勉強会用に短くしている。既定は 60 秒)
        autoscaling.knative.dev/window: 30s
    spec:
      automountServiceAccountToken: false
      # 1 つの Pod が同時に処理するリクエストの数。超えると Pod が増える
      containerConcurrency: 20
      containers:
        - image: ${IMAGE}
          ports:
            - containerPort: 3000
          env:
            - name: APP_VERSION
              value: "${tag}"
            - name: LOAN_APPLICATION_API_URL
              value: http://loan-application-service.${BACKENDS}
            - name: LOAN_STATUS_API_URL
              value: http://loan-status-service.${BACKENDS}
            - name: LOAN_NOTIFICATION_API_URL
              value: http://loan-notification-service.${BACKENDS}
          readinessProbe:
            httpGet: { path: /api/hello }
          resources:
            requests: { cpu: 10m, memory: 128Mi }
            limits: { memory: 256Mi }
          securityContext:
            runAsNonRoot: true
            runAsUser: 1000
            allowPrivilegeEscalation: false
            capabilities: { drop: [ALL] }
            seccompProfile: { type: RuntimeDefault }
YAML
