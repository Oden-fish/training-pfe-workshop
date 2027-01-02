# Ch9-2. 開発の速さを測る(DORA メトリクス)

プラットフォームを作った結果、アプリチームは本当に速く、安全にリリースできるようになったのでしょうか。**DORA メトリクス**は、それを測るための代表的な指標です。

| 指標 | 内容 | この節 |
|---|---|---|
| デプロイの頻度 | どのくらいの頻度で、環境に出しているか | 測る |
| 変更のリードタイム | コミットしてから、環境に出るまでの時間 | 測る |
| 変更失敗率 | デプロイのうち、問題を起こした割合 | 扱わない |
| 失敗したデプロイの復旧時間 | 問題が起きてから、直るまでの時間 | 扱わない |

後の 2 つには、「何を失敗とするか」をチームで決め、障害の記録と結び付ける必要があります。まず、自動で測れる 2 つから始めます。

## 仕組み

```
CI(make image)── コミットの時刻をラベルに入れたイメージ ──▶ レジストリ
                                                                │ ③ 時刻を読む
Argo CD ── ① 同期が終わって、正常に動いた ──▶ DORA メトリクスのサービス ◀── ④ Prometheus ─▶ Grafana
            (CloudEvents)                       ② サービスごとの CDEvents にして記録
```

1. **Argo CD の通知の機能**が、環境の同期が終わって正常に動いたときに、イベントを送ります(`cluster/dora/argocd-notifications.yaml`)。イベントの形式は、[CloudEvents](https://cloudevents.io/) です。
2. DORA メトリクスのサービス(`training-pfe-dora-metrics-service`)が、サービスごとの「デプロイされた」というイベントに変換します。形式は、CI/CD のイベントの標準である [CDEvents](https://cdevents.dev/) の `service.deployed` です。**前回とイメージが変わったサービスだけ**を記録します。
3. イメージのラベル `platform.example.com/committed-at` から、コミットの時刻を読みます。デプロイの時刻との差が、変更のリードタイムです。
4. 集計した値を Prometheus が読み、Grafana に出します。

アプリチームの作業は増えません。これまでどおり PR をマージするだけで、記録が残ります。

## 前提

- [Ch9-1](01-observability.md) の `make observability` が終わっていること。
- 4 つのサービスのイメージが、ラベルの付いたバージョンになっていること。次のように確かめます(`<タグ>` は `make environments` で出るもの)。

```bash
source versions.env
docker pull -q "$IMAGE_REGISTRY/$IMAGE_NAMESPACE/loan-portal-service:<タグ>"
docker inspect "$IMAGE_REGISTRY/$IMAGE_NAMESPACE/loan-portal-service:<タグ>" --format '{{json .Config.Labels}}'
```

```
{"platform.example.com/committed-at":"2027-01-01T12:00:00+09:00"}
```

## 1. DORA メトリクスのサービスを入れる

```bash
make dora
```

数十秒で、Argo CD から最初のイベントが届きます。

```bash
curl -s http://dora.localhost:8080/deployments | jq
```

```
[
  {
    "environment": "dev",
    "service": "loan-application-service",
    "image": "docker.io/<namespace>/loan-application-service:sha-xxxxxxx",
    "deployedAt": "2027-01-01T04:56:46Z",
    "committedAt": "2026-12-18T17:12:26+09:00",
    "baseline": true
  },
  ...
```

`baseline: true` は、「サービスを入れた時点で、すでに動いていたもの」です。いつデプロイされたのかが分からないので、集計には入れません。

## 2. デプロイして、測る

どれか 1 つのサービスで、小さな変更をマージします(Ch4-3 と同じ流れです。README の 1 行でも構いません)。CI がイメージを作り、環境リポジトリの PR が自動でマージされ、Argo CD が dev に反映します。

Ch8 の `rollout.enabled: true` を使っていて、portal を変えたときは、`promote` して全体に出し終わった時点で記録されます。

反映されたら、集計を見ます。

```bash
curl -s "http://dora.localhost:8080/dora?days=7" | jq -c '.[] | select(.deployments > 0)'
```

```
{"environment":"dev","days":7,"deployments":1,"deploymentsPerDay":0.14285714285714285,"leadTimeSamples":1,"medianLeadTimeSeconds":512}
{"environment":"dev","service":"loan-portal-service","days":7,"deployments":1,...}
```

`medianLeadTimeSeconds` が、コミットから dev に出るまでの秒数です。`service` の無い行は、環境全体の値です。

Grafana の「DORA メトリクス: デプロイの頻度と変更のリードタイム」でも、同じ値を見られます(反映まで 30 秒ほどかかります)。

## 3. 数え方を確かめる

| 場合 | デプロイの頻度 | 変更のリードタイム |
|---|---|---|
| 新しいイメージが出た | 数える | 数える |
| 設定だけを変えた(フラグなど。イメージは同じ) | 数えない | 数えない |
| 前より古いバージョンに戻した | 数える | 数えない(古いコミットからの時間になり、実態と合わないため) |
| イメージにラベルが無い | 数える | 数えない |
| カナリアの途中、Blue/Green の切り替え前(Ch8) | 数えない(100% になって Healthy になった時点で数える) | 同左 |

リードタイムは、平均ではなく**中央値**です。長い間放置されていた 1 件があっても、値が大きくずれません。

## 測った値の使い方

- **チームどうしを比べるためではなく、同じチームの変化を見るために使います。** サービスの性質が違えば、適切な頻度も違います。
- 目標の数字にすると、意味のない小さなデプロイを増やすなど、数字を良く見せる行動を招きます。
- staging と production では、値の意味が変わります。リリースブランチに変更を長くためると、production のリードタイムが延びます。どこで待っているのかを、dev の値と比べて考えてみてください。

## うまくいかないとき

| 症状 | 確かめ方 |
|---|---|
| `/deployments` が `[]` のまま | `kubectl -n argocd get applications` で、`Synced` かつ `Healthy` か。イベントは、その状態になってから送られる。送れなかったときは `kubectl -n argocd logs deployment/argocd-notifications-controller` にエラーが出る |
| `committedAt` が無い | `kubectl -n dora logs deployment/dora-metrics-service` に `commit time is unknown` が出ていれば、レジストリから読めていない。何も出ていなければ、イメージにラベルが無い |
| `cannot tell which image is new` がログに出る | 短い間に 2 回デプロイされ、どれが新しいのかを決められなかった。このときは記録しない |

## 補足

- **記録の保存先**: PersistentVolume の中のファイルです。Pod を作り直しても残りますが、クラスターを消すと消えます。
- **private のレジストリ**: イメージのラベルを読む認証の設定が要ります。`training-pfe-dora-metrics-service` の README を参照してください。
- **Knative Eventing**: イベントの送り元や受け取り手が増えたら、間に仲介役(Broker)を置きます。[Ch9-3](03-cloudevents.md) で扱います。
