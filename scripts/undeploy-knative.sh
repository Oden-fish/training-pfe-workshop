#!/usr/bin/env bash
# make undeploy-knative が使う。Knative の Service と、Knative Serving を消す。
#   undeploy-knative.sh <アプリの名前空間> <マニフェスト>...   (KUBECTL: 接続先を指定した kubectl)
#
# Knative の Pod は終了の猶予が長い(アプリは 5 分、activator は 10 分)。Pod が残ったまま名前空間を消すと、
# その猶予に合わせて何分も待たされるので、先に Pod を終わらせてから、名前空間を消す
set -euo pipefail

app_namespace="$1"
shift
read -ra kubectl <<< "${KUBECTL:-kubectl}"

delete_pods() {
  "${kubectl[@]}" -n "$1" delete deployment,replicaset --all --ignore-not-found
  # --force を付けると出る警告は、ここでは問題にならない(Pod の終了を待たないことの注意)
  "${kubectl[@]}" -n "$1" delete pods --all --grace-period=0 --force --ignore-not-found 2> /dev/null
}

if "${kubectl[@]}" get crd services.serving.knative.dev > /dev/null 2>&1; then
  # コントローラーが動いている間に消し、HTTPRoute などを片付けさせる
  "${kubectl[@]}" -n "$app_namespace" delete ksvc --all --ignore-not-found --timeout=60s
fi
delete_pods "$app_namespace"
"${kubectl[@]}" delete namespace "$app_namespace" --ignore-not-found --timeout=180s

# webhook の Pod が止まっているのに設定だけが残ると、以後の削除が webhook のエラーで拒否される。先に設定を消す
"${kubectl[@]}" delete --ignore-not-found validatingwebhookconfiguration \
  config.webhook.serving.knative.dev validation.webhook.serving.knative.dev \
  config.webhook.gateway-api.networking.internal.knative.dev
"${kubectl[@]}" delete --ignore-not-found mutatingwebhookconfiguration webhook.serving.knative.dev
# Gateway が残っていると、Istio が Gateway の Pod を作り直す
"${kubectl[@]}" -n knative-serving delete gateway.gateway.networking.k8s.io --all --ignore-not-found
delete_pods knative-serving
files=()
for f in "$@"; do files+=(-f "$f"); done
exec 3>&1
# もう一度実行したときなど、CRD が先に消えていると「その種類が無い」というエラーになる。消すものが無いだけなので、これは無視する
if ! errors="$("${kubectl[@]}" delete --ignore-not-found --timeout=180s "${files[@]}" 2>&1 >&3)"; then
  if others="$(grep -v -e '^resource mapping not found' -e '^ensure CRDs are installed first' <<< "$errors")"; then
    echo "$others" >&2
    exit 1
  fi
fi
