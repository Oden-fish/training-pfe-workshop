# Ch9-1. アプリの中で起きていることを見る(トレースとメトリクス)

与信審査アプリは、1 回の申込を 4 つのサービスで処理します。「申込が遅い」と言われたとき、どのサービスのどの処理が遅いのかは、1 つのサービスのログを見ても分かりません。

Ch9 では、プラットフォームチームが**監視の仕組みを用意し、アプリチームは設定を 1 つ有効にするだけで使える**ようにします。

| 節 | 内容 |
|---|---|
| Ch9-1(この節) | アプリのトレースとメトリクスを見る |
| [Ch9-2](02-dora.md) | デプロイの頻度と変更のリードタイム(DORA メトリクス)を測る |
| [Ch9-3](03-cloudevents.md) | CI と CD のイベントを、Broker に集めて配る |

## 仕組み

```
portal(Node.js) ─┐
application(Java)─┤ トレース、メトリクス           ┌─ トレース ──▶ Jaeger
status(Java)─────┼────────────────▶ OpenTelemetry ─┤
notification(Go)─┘  (OTLP)          Collector      └─ メトリクス ─▶ Prometheus ─▶ Grafana
```

- **トレース**: 1 つのリクエストが、どのサービスのどの処理を通り、それぞれ何ミリ秒かかったかの記録です。サービスの間では、HTTP と Kafka のメッセージのヘッダー(`traceparent`)で、同じリクエストであることを伝えます。
- **メトリクス**: リクエストの数、応答の時間、メモリの使用量などの数値です。
- **OpenTelemetry Collector**: アプリからの受け口です。アプリは Collector に送るだけで、保存先を知りません。保存先を別の製品に変えるときも、アプリは変えません。

アプリに計測の処理を入れることを**計装**(instrumentation)と呼びます。言語によって方法が違います。

| サービス | 方法 | アプリのコードの変更 |
|---|---|---|
| portal(Node.js)、application と status(Java) | **自動計装**。OpenTelemetry Operator が、Pod を作るときに計装の部品を入れる | なし |
| notification(Go) | **手動の計装**。コードに書く(`internal/telemetry`)。Operator は送り先などの環境変数だけを入れる | あり |

Go は実行ファイルにコンパイルされるので、Java や Node.js のように後から部品を入れられません。eBPF で自動計装する方法もありますが、強い権限が要るので使いません。

## 前提

- Ch4 の状態(dev 環境が Argo CD で動いていて、環境リポジトリの PR で変えられる)。Ch7 と Ch8 の機能は、使っていても使っていなくても構いません。
- notification と chart が、Ch9 の機能が入ったバージョンになっていること。
- サーバーのメモリに余裕があること。監視スタックと計装で、合わせて 1.5 GB ほど増えます。

## 1. 監視スタックを入れる

`training-pfe-workshop` の Dev Container で実行します。

```bash
git pull
make observability
```

初めてのときは、イメージの取得で 5〜10 分かかります(Grafana だけで約 500 MB)。終わったら、ブラウザで画面を開けます。勉強会用なので、ログインは要りません。

| 画面 | URL | 見るもの |
|---|---|---|
| Grafana | `http://grafana.localhost:8080/` | ダッシュボード |
| Jaeger | `http://jaeger.localhost:8080/` | トレース |
| Prometheus | `http://prometheus.localhost:8080/` | メトリクスを直接調べる(PromQL) |

## 2. dev のアプリの計装を有効にする

環境リポジトリ(`training-pfe-loan-screening-environments`)で、`envs/dev/values.yaml` に次の 2 行を足します。

```yaml
observability:
  enabled: true
```

PR を出して、マージします。

```bash
git switch -c feature/dev-observability
git commit -am "feat: dev のトレースとメトリクスを有効にする"
git push -u origin feature/dev-observability
gh pr create --fill
gh pr merge --squash --delete-branch
```

1〜3 分で、4 つのサービスの Pod が作り直されます。Java の 2 つは、起動に普段より時間がかかります(計装の部品が、起動のときにクラスを書き換えるため)。

> **Ch8 の `rollout.enabled: true` を使っているときは、portal の新しい Pod が確認待ちで止まります。** 計装のアノテーションも Pod の変更なので、イメージが同じでもカナリアや Blue/Green が始まるためです。次のコマンドで先に進めてください。
>
> ```bash
> kubectl argo rollouts -n loan-screening-dev promote --full loan-portal-service
> ```

```bash
kubectl -n loan-screening-dev get pods
```

chart が変えたのは、Pod のアノテーションだけです。

```bash
kubectl -n loan-screening-dev get pod -l app.kubernetes.io/name=loan-application-service \
  -o jsonpath='{.items[0].metadata.annotations}{"\n"}{.items[0].spec.initContainers[*].name}{"\n"}'
```

`instrumentation.opentelemetry.io/inject-java: observability/default` というアノテーションを見て、Operator が initContainer を足しています。

## 3. 1 つのリクエストを追う

`http://dev.localhost:8080/` を開き、メッセージを送ります(Mailpit に通知のメールが届くところまで、4 つのサービスを通ります)。

Jaeger を開き、**Service** に `loan-portal-service` を選んで **Find Traces** をクリックします。`POST /api/hello/events` の行を開くと、次のように並びます。

```
loan-portal-service        POST /api/hello/events
  loan-application-service   POST /hello/events
    loan-application-service   loan-application-events publish      ← Kafka に送る
      loan-status-service        loan-application-events process    ← Kafka から受け取る
      loan-notification-service  loan-application-events process
        loan-notification-service  send notification                ← メールを送る
```

見るところ:

- **横の長さ**が、かかった時間です。どのサービスが時間を使っているかが分かります。
- **Kafka の前後もつながっています。** application はメッセージを送った時点で応答を返し、status と notification は、その後に別々に処理します。
- Ch7 の Dapr を有効にしているときは、Kafka の 3 行の代わりに、application の `dapr.proto.runtime.v1.Dapr/PublishEvent` と、status と notification の `POST /dapr/events/hello` が出ます。Dapr を通しても、1 つのトレースにつながります。
- `send notification` は、notification のコードに手動で書いた区間です。知りたい処理の単位で、名前を付けて記録できます。

有効にした直後の 1 回目は、どのサービスも遅くなります。何回か送って比べてみてください。

## 4. ダッシュボードを見る

Grafana の **Dashboards** で「与信審査アプリ: リクエストとリソース」を開き、「環境(名前空間)」に `loan-screening-dev` を選びます。サービスごとのリクエストの数、エラーの割合、応答の時間、Java のヒープ、Pod の再起動の回数が出ます。

リクエストを続けて送ると、グラフが動きます。

```bash
make traffic BASE_URL=http://dev.localhost:8080 COUNT=200
```

ダッシュボードの定義は、`cluster/observability/dashboards/` にあります。画面で作ったものは Grafana の Pod を作り直すと消えるので、残したいものは JSON をここに置きます。

## プラットフォームチームが決めていること

`cluster/observability/otel.yaml` に、全アプリに共通の設定があります。アプリチームは、これを知らなくても使えます。

| 設定 | 内容 |
|---|---|
| `sampler` | すべてのリクエストを記録する。利用者の多い本番では、割合を下げて量を抑える |
| `filter/probes` | Kubernetes のヘルスチェックのトレースを捨てる |
| `OTEL_NODE_DISABLED_INSTRUMENTATIONS` | Node.js の細かすぎる区間(DNS、TCP の接続など)を記録しない |

## 元に戻す

環境リポジトリの `observability.enabled` を `false` にすると、Pod が作り直され、計装が外れます。

監視スタックは、次のコマンドで止められます。メモリを多く使う Prometheus、Grafana、Jaeger だけを止めるので、メモリを空けたいときに使います。`make observability` で元に戻ります(Jaeger のトレースは、止めると消えます)。

```bash
make observability-stop
```

## うまくいかないとき

| 症状 | 原因と確かめ方 |
|---|---|
| Jaeger にサービスが出ない | 計装を有効にした後に作られた Pod か。Operator は Pod を作るときにだけ部品を入れる。`make observability` が後だったときは、`kubectl -n loan-screening-dev rollout restart deployment` で作り直す(portal を Rollout で動かしているときは `kubectl argo rollouts -n loan-screening-dev restart loan-portal-service` も) |
| portal だけトレースに出ない | カナリアか Blue/Green の確認待ちで、計装の入った新しい Pod に切り替わっていない。手順 2 の `promote` で進める |
| notification だけトレースに出ない | イメージが古い。`make environments` でタグを確かめる |
| Java の Pod が `CreateContainerConfigError` になる | chart が古い(計装の initContainer を動かす UID の指定が無い) |
| クラスター全体が遅い | メモリが足りない。`docker stats --no-stream` で確かめる。使わない環境(staging、production)を消すか、計装を無効にする |
| Jaeger のトレースが消えた | Jaeger はメモリに保存するので、Pod が作り直されると消える |

## 補足

- **Grafana の中でトレースを見ないのはなぜか**: Grafana の Jaeger 用のデータソースが使う古い API が、Jaeger v2.21 で無くなったためです。Grafana に画面をまとめたいときは、保存先を Grafana Tempo に変えます。Collector の送り先を変えるだけで、アプリは変わりません。
- **ログ**: この教材では集めていません。`kubectl logs` で見ます。
