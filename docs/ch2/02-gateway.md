# Ch2-2. クラスターの入口(Gateway API と Istio)を用意する

クラスターの外からアプリに接続するための入口と、アプリ間の通信を暗号化するサービスメッシュを用意します。元の教材で使っていた ingress-nginx はメンテナンスが終了しているので、後継の標準である **Gateway API** を使います。実装は **Istio** です。

```bash
make gateway
```

このターゲットは、次の 6 つを順に入れます。

| 入れるもの | 役割 |
|---|---|
| Gateway API の CRD | `Gateway`、`HTTPRoute` などの API の定義 |
| `istio-base`(Helm) | Istio の CRD |
| `istiod`(Helm) | Istio のコントロールプレーン。`Gateway` を監視し、入口の Envoy を自動で作る |
| `istio-cni`(Helm) | メッシュに入れた Pod の通信を、ztunnel に向ける |
| `ztunnel`(Helm) | ノードごとに 1 つ動くプロキシ。メッシュに入れた Pod の間の通信を mTLS で暗号化する |
| [`cluster/gateway/gateway.yaml`](../../cluster/gateway/gateway.yaml) | クラスターで共有する `Gateway`(名前空間 `gateway-system`、名前 `shared`) |

確認します。

```bash
kubectl get pods -n istio-system         # istiod、istio-cni-node、ztunnel が Running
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

## サービスメッシュ(ambient)

Istio のデータプレーンには、Pod ごとに Envoy を入れる **sidecar** と、ノードごとの ztunnel を共有する **ambient** の 2 つの方式があります。この教材では ambient を使います。Pod にコンテナを追加しないので、メモリの消費が少なく、メッシュに入れるときにアプリの Pod を作り直す必要もありません。

メッシュに入るのは、ラベル `istio.io/dataplane-mode=ambient` を付けた名前空間の Pod だけです。アプリの名前空間には、Ch2-4 の `make deploy-local` がこのラベルを付けます。

## 役割の分担

Gateway API では、入口とルートの持ち主を分けられます。

- **プラットフォームチーム**: `Gateway` を用意し、ポート、TLS、どの名前空間から使えるかを決めます。
- **アプリチーム**: 自分の名前空間に `HTTPRoute` を作り、`Gateway` に結び付けます(この教材では Helm chart に入っています)。

## 補足

- **cloud-provider-kind を使わない理由**: KinD で `LoadBalancer` の Service を使うためのツールですが、独自の Gateway API のコントローラーも動かすため、Istio と役割が重なります。また、割り当てられる IP アドレスは Docker のネットワークのもので、PC からのポート転送が面倒になります。
- **NetworkPolicy を使うときは、15008 番を許可します。** ambient では、メッシュの中の通信は宛先の Pod の 15008 番(HBONE)に届きます。アプリのポートだけを許可する NetworkPolicy があると、メッシュに入れたとたんに通信が止まります。Strimzi は Kafka 用の NetworkPolicy を自動で作るので、アプリの chart で 15008 番を許可しています。
- **waypoint はまだ入れません。** ztunnel が扱うのは L4(mTLS と、接続元による許可・拒否)までです。HTTP の内容による制御が必要になったら、waypoint(名前空間ごとの Envoy)を追加します。
