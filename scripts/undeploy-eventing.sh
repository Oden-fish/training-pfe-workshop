#!/usr/bin/env bash
# make undeploy-eventing が使う。Broker と Trigger、Knative Eventing を消し、Tekton がイベントを送らないように戻す。
#   undeploy-eventing.sh <Knative Eventing のマニフェスト>...   (KUBECTL: 接続先を指定した kubectl)
set -euo pipefail

read -ra kubectl <<< "${KUBECTL:-kubectl}"

if "${kubectl[@]}" get configmap config-events -n tekton-pipelines > /dev/null 2>&1; then
  # make eventing が足した項目(field manager が workshop のもの)だけを消す
  "${kubectl[@]}" apply --server-side --field-manager=workshop -f - <<YAML
apiVersion: v1
kind: ConfigMap
metadata:
  name: config-events
  namespace: tekton-pipelines
YAML
fi

if "${kubectl[@]}" get crd brokers.eventing.knative.dev > /dev/null 2>&1; then
  # コントローラーが動いている間に消し、Broker が作った Channel などを片付けさせる
  "${kubectl[@]}" -n platform-events delete trigger.eventing.knative.dev,broker.eventing.knative.dev --all --ignore-not-found --timeout=60s
fi
"${kubectl[@]}" delete namespace platform-events --ignore-not-found --timeout=180s

# webhook の Pod が止まっているのに設定だけが残ると、以後の削除が webhook のエラーで拒否される。先に設定を消す
"${kubectl[@]}" delete --ignore-not-found validatingwebhookconfiguration \
  config.webhook.eventing.knative.dev validation.webhook.eventing.knative.dev validation.inmemorychannel.eventing.knative.dev
"${kubectl[@]}" delete --ignore-not-found mutatingwebhookconfiguration \
  webhook.eventing.knative.dev sinkbindings.webhook.sources.knative.dev inmemorychannel.eventing.knative.dev
# Pod の終了の猶予が長いので、先に終わらせてから名前空間を消す(--force の警告は、ここでは問題にならない)
"${kubectl[@]}" -n knative-eventing delete deployment,statefulset,replicaset --all --ignore-not-found
"${kubectl[@]}" -n knative-eventing delete pods --all --grace-period=0 --force --ignore-not-found 2> /dev/null

files=()
for f in "$@"; do files+=(-f "$f"); done
exec 3>&1
# CRD が先に消えていると「その種類が無い」というエラーになる。消すものが無いだけなので、これは無視する
if ! errors="$("${kubectl[@]}" delete --ignore-not-found --timeout=180s "${files[@]}" 2>&1 >&3)"; then
  if others="$(grep -v -e '^resource mapping not found' -e '^ensure CRDs are installed first' <<< "$errors")"; then
    echo "$others" >&2
    exit 1
  fi
fi
