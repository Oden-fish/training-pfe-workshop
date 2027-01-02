# Ch9-3. CI と CD のイベントを、1 か所に集めて配る(CloudEvents、Knative Eventing)

Ch9-2 では、Argo CD が DORA メトリクスのサービスに、イベントを直接送りました。受け手が 1 つのうちは、これで十分です。

受け手が増えると困ります。「デプロイされたらチャットに知らせたい」「CI の失敗を集計したい」と思うたびに、Argo CD や Tekton に送り先を書き足すことになります。受け手が止まっていると、その間のイベントは失われます。

この節では、間に **Broker**(仲介役)を置きます。送る側は Broker に送るだけ、受け取る側は欲しい種類を Broker に伝えるだけになります。

## 仕組み

```
Argo CD ──────┐  デプロイされた              ┌─▶ DORA メトリクスのサービス ─┐
              ├──────────────▶ Broker ──┤                                   │
Tekton ───────┘  CI が終わった          ▲   └─▶ event-viewer(すべてを表示)  │
                                         │                                   │
                                         └──── CDEvents(共通の形)───────────┘
```

| 用語 | 内容 |
|---|---|
| [CloudEvents](https://cloudevents.io/) | イベントの「封筒」の標準。ID、種類(`type`)、送り元(`source`)、時刻などの書き方を決める。中身の形は決めない |
| [CDEvents](https://cdevents.dev/) | CI/CD のイベントの「中身」の標準。CloudEvents の封筒に入れて送る。例: `dev.cdevents.service.deployed`、`dev.cdevents.pipelinerun.finished` |
| Broker | イベントの受け口。届いたイベントを、条件に合う Trigger に配る |
| Trigger | 「この種類のイベントを、ここに届ける」という登録。受け手ごとに 1 つ作る |

Broker と Trigger は、**Knative Eventing** の機能です(Ch8-3 の Knative Serving とは別に入れられます)。

Argo CD も Tekton も CloudEvents を送れますが、中身は製品ごとに違います。そこで、DORA メトリクスのサービスが記録のついでに **CDEvents に変換し、Broker に送り返します**。ほかの受け手は CDEvents だけを見ればよく、Argo CD や Tekton を別の製品に替えても変更は要りません。

## 前提

- [Ch9-2](02-dora.md) の `make dora` が終わっていること。
- Tekton のイベントも見るときは、[Ch3-2](../ch3/02-tekton.md) の `make tekton` と、`training-pfe-platform-pipelines` の `make install` が終わっていること。GitHub Actions だけを使っている場合は、Tekton の部分(手順 3)を飛ばせます。
- サーバーのメモリに、500 MB ほどの余裕があること。監視スタックや Tekton も動いているときは、CPU にも余裕が要ります。足りないときは、使わない環境(staging、production)を先に消してください。

## 1. Broker を入れる

`training-pfe-workshop` の Dev Container で実行します。

```bash
git pull
make eventing
```

数分かかります。Knative Eventing と Broker を入れた後、Argo CD と Tekton の送り先を Broker に切り替えます。

```bash
kubectl -n platform-events get broker,trigger
```

どれも `READY` が `True` になっていれば、準備完了です。

Trigger の中身を見てみましょう(`cluster/eventing/dora-trigger.yaml`)。

```yaml
filters:
  - any:
      - exact: { type: com.example.argocd.application.deployed.v1 }
      - exact: { type: dev.tekton.event.pipelinerun.successful.v1 }
      - exact: { type: dev.tekton.event.pipelinerun.failed.v1 }
```

DORA メトリクスのサービスは、この 3 種類だけを受け取ります。自分が送る CDEvents は条件に入れません。入れると、自分が送ったものが自分に戻ってきます。

## 2. デプロイのイベントを見る

Ch9-2 の手順 2 と同じように、どれか 1 つのサービスで小さな変更をマージし、dev に反映させます。

反映されたら、Broker に届いたイベントを見ます。

```bash
make events
```

```
2027-01-02T04:10:21Z  com.example.argocd.application.deployed.v1            /argocd/applications/loan-screening-dev
2027-01-02T04:10:21Z  dev.cdevents.service.deployed.0.3.0                   loan-portal-service
```

1 行目は Argo CD が送ったもの、2 行目は DORA メトリクスのサービスが CDEvents に変換して送ったものです。

中身は、event-viewer のログで見られます。

```bash
kubectl -n platform-events logs deployment/event-viewer | grep -A 40 'type: dev.cdevents.service.deployed' | tail -41
```

`artifactId` は、`pkg:oci/loan-portal-service?...` という形になっています。これは [Package URL](https://github.com/package-url/purl-spec) という、パッケージの名前の標準的な書き方です。

## 3. CI のイベントを見る

`training-pfe-platform-pipelines` の Dev Container で、CI を 1 回動かします。

```bash
make run REPO=loan-notification-service
tkn pipelinerun logs --last -f -n ci
```

終わったら、`training-pfe-workshop` に戻ってイベントを見ます。

```bash
make events | tail -20
```

Tekton は、Task と Pipeline の状態が変わるたびにイベントを送るので、数が多くなります。DORA メトリクスのサービスが受け取るのは、このうち最後の `dev.tekton.event.pipelinerun.successful.v1`(失敗したときは `failed.v1`)だけです。

CI の集計を見ます。

```bash
curl -s "http://dora.localhost:8080/pipelines?days=7" | jq
```

```json
[
  {
    "repository": "loan-notification-service",
    "days": 7,
    "runs": 1,
    "failures": 0,
    "successRate": 1,
    "medianDurationSeconds": 212
  }
]
```

Grafana の「DORA メトリクス: デプロイの頻度と変更のリードタイム」にも、CI の実行の回数と所要時間が出ます(出ないときは、ダッシュボードが古いので `make observability` をもう一度実行します)。変更のリードタイムが長いときに、CI の時間が原因かどうかを確かめられます。

## 4. 受け手が止まっていても、イベントを失わない

DORA メトリクスのサービスを止めます。

```bash
kubectl -n dora scale deployment/dora-metrics-service --replicas=0
```

この間に、手順 2 か手順 3 をもう一度行います。`make events` で、イベントが Broker に届いていることを確かめます。

サービスを戻します。

```bash
kubectl -n dora scale deployment/dora-metrics-service --replicas=1
```

しばらくすると、止まっていた間のイベントが届きます。

```bash
kubectl -n dora logs deployment/dora-metrics-service -f
```

Broker は、1 秒、2 秒、4 秒…と間隔を空けて、10 回まで送り直します(合わせて約 17 分。`cluster/eventing/broker.yaml` の `delivery`)。止めていた時間が長いほど、次の送り直しまでの待ち時間も長くなります。

同じイベントが 2 回届くこともあります(「少なくとも 1 回」届ける仕組みのため)。受け手は、2 回届いても結果が変わらないように作ります。DORA メトリクスのサービスは、記録済みのデプロイと CI の実行を数え直しません。

## 5. 受け手を変えてみる

受け手の側だけで、受け取るイベントを変えられます。event-viewer を、CDEvents だけを受け取るようにします。

```bash
kubectl -n platform-events patch trigger event-viewer --type merge \
  -p '{"spec":{"filters":[{"prefix":{"type":"dev.cdevents."}}]}}'
```

デプロイか CI をもう一度行うと、`make events` に増えるのは `dev.cdevents.` で始まるものだけになります。Argo CD にも Tekton にも、変更は要りません。

チャットへの通知などを作るときも同じです。CDEvents を HTTP で受け取るサービスを作り、Trigger を 1 つ足すだけで済みます。

元に戻すには、条件を消します。

```bash
kubectl -n platform-events patch trigger event-viewer --type merge -p '{"spec":{"filters":null}}'
```

## 元に戻す

```bash
make undeploy-eventing
```

Broker と Knative Eventing が消え、Argo CD は DORA メトリクスのサービスに直接送る形に戻ります。デプロイと CI の記録は残ります。

## うまくいかないとき

| 症状 | 確かめ方 |
|---|---|
| `make events` に何も出ない | `kubectl -n platform-events get broker,trigger` で `READY` を確かめる。event-viewer の Pod が作り直されると、それより前のログは消える |
| Argo CD のイベントが出ない | `kubectl -n argocd logs deployment/argocd-notifications-controller` にエラーが無いか。イベントは、同期が終わって `Healthy` になってから送られる |
| Tekton のイベントが出ない | `make eventing` の後に `make tekton` を実行した場合は、もう一度 `make eventing` を実行する。`kubectl -n tekton-pipelines logs deployment/tekton-events-controller` にエラーが無いか |
| `make eventing` が `failed calling webhook` で失敗する | Knative の webhook の Pod が起動しきっていない(メモリや CPU が足りないと、再起動を繰り返す)。`kubectl -n knative-eventing get pods` がすべて `Running` になってから、もう一度 `make eventing` を実行する |
| Tekton のイベントは出るが、`/pipelines` が空 | Pipeline がまだ終わっていないか、取り消された(取り消したものは数えない) |
| Argo CD のイベントは出るが、`service.deployed` が出ない | イメージが変わっていない同期か、そのサービスを初めて見たとき(`baseline`)は送らない。それ以外のときは `kubectl -n dora logs deployment/dora-metrics-service` を見る |

## 補足

- **イベントの保存場所**: この教材の Broker は、イベントをメモリに置きます(InMemoryChannel)。Knative の Pod が作り直されると、配り終えていないイベントは消えます。本番では、Kafka を使う Broker(Knative Kafka Broker)などに替えます。送る側も受け取る側も変更は要りません。
- **GitHub Actions のイベント**: この教材では集めていません。参加者のクラスターは外から接続できず、GitHub からイベントを送れないためです。外から接続できるクラスターなら、GitHub の webhook を CloudEvents に変換して、Broker に送れます。
- **誰でも送れる**: この Broker は、クラスターの中のどの Pod からでもイベントを受け取ります。本番では、送り手を認証するか(Knative Eventing の OIDC 認証)、ネットワークで制限します。
- **アプリのイベントとの違い**: 与信審査アプリの「申し込まれた」などのイベントは、Kafka(Ch7 では Dapr 経由)で運んでいます。業務のイベントとプラットフォームのイベントは、管理する人も保存する期間も違うので、分けています。
