# Ch2-2. クラスターの入口(Gateway API と Istio)を用意する

クラスターの外からアプリに接続するための入口を作ります。元の教材で使っていた ingress-nginx はメンテナンスが終了しているので、後継の標準である **Gateway API** を使います。実装は **Istio** です。

```bash
make gateway
```

このターゲットは、次の 4 つを順に入れます。

| 入れるもの | 役割 |
|---|---|
| Gateway API の CRD | `Gateway`、`HTTPRoute` などの API の定義 |
| `istio-base`(Helm) | Istio の CRD |
| `istiod`(Helm) | Istio のコントロールプレーン。`Gateway` を監視し、入口の Envoy を自動で作る |
| [`cluster/gateway/gateway.yaml`](../../cluster/gateway/gateway.yaml) | クラスターで共有する `Gateway`(名前空間 `gateway-system`、名前 `shared`) |

確認します。

```bash
kubectl get gateway -n gateway-system    # PROGRAMMED が True
kubectl get pods,svc -n gateway-system   # shared-istio の Pod が Running、Service が NodePort(80:30080)
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8080/   # 404(まだ HTTPRoute が無い)
```

## 通信の経路

```
PC のブラウザ ──(VS Code のポート転送)──▶ サーバーの 127.0.0.1:8080
   ──(KinD の extraPortMappings)──▶ ノードの 30080(NodePort)──▶ Envoy(shared-istio)
   ──(HTTPRoute)──▶ アプリの Service
```

## 役割の分担

Gateway API では、入口とルートの持ち主を分けられます。

- **プラットフォームチーム**: `Gateway` を用意し、ポート、TLS、どの名前空間から使えるかを決めます。
- **アプリチーム**: 自分の名前空間に `HTTPRoute` を作り、`Gateway` に結び付けます(この教材では Helm chart に入っています)。

## 補足

- **cloud-provider-kind を使わない理由**: KinD で `LoadBalancer` の Service を使うためのツールですが、独自の Gateway API のコントローラーも動かすため、Istio と役割が重なります。また、割り当てられる IP アドレスは Docker のネットワークのもので、PC からのポート転送が面倒になります。
- **サイドカーはまだ入れません。** ここでは Istio を入口としてだけ使います。アプリ間の通信に Istio を使うかどうか(sidecar / ambient)は、後の章で扱います。
