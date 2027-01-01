# Ch8-3. リビジョンと割合で出し分ける(Knative Serving)

Argo Rollouts は、Kubernetes の Deployment に「出し方」を足すものでした。Knative Serving は、**アプリの動かし方そのものを簡単にする**仕組みです。コンテナのイメージを指定するだけで、URL、振り分け、リクエストの数に合わせた Pod の増減までを用意します。Google Cloud Run のようなサービスを、自分たちのクラスターで提供するときの土台になります。

この節では、portal を Knative の Service としても動かし、次の 3 つを試します。

- 使われていないときは、Pod を **0 台**にする
- 変更のたびに**リビジョン**ができ、割合やタグで出し分ける
- タグの URL とヘッダーで、確認する人だけが新しいリビジョンを使う

> この節は、Knative を知るための体験です。与信審査アプリの環境(dev / staging / production)は変えません。GitOps も使わず、`kubectl` で直接操作します。別の名前空間 `loan-knative` に portal だけを動かし、バックエンドは dev 環境のものを使います。

## 前提

- dev 環境が動いていること(Ch4)。portal は Ch8 のバージョン(画面に「バージョン」が出る)。
- メモリ: Knative の制御プレーンで、requests が約 0.6 GB 増えます。

## 1. Knative Serving を入れる

`training-pfe-workshop` の Dev Container で実行します。

```bash
make knative                          # 1〜3 分かかる
kubectl -n knative-serving get pods
```

| 入れるもの | 役割 |
|---|---|
| `controller`、`webhook` | Knative の Service から、リビジョン、Deployment、ルートを作る |
| `autoscaler` | リクエストの数を見て、Pod の数を決める |
| `activator` | Pod が 0 台のときにリクエストを受け取って待たせ、Pod が起動したら渡す |
| `net-gateway-api-controller` | ルートを、Gateway API の HTTPRoute にする。Ch2-2 で作った共有の Gateway をそのまま使う |
| `knative-local-gateway`(Gateway) | クラスターの中だけで使う URL の入口 |

> Knative の Service(`services.serving.knative.dev`)は、Kubernetes の Service とは別のリソースです。短い名前は `ksvc` です。

## 2. portal を動かす

イメージのタグは、dev で動いているものを使います(`make environments` で確かめられます)。

```bash
make knative-app TAG=sha-aaaaaaa
```

```
NAME                                      URL                                                 LATESTCREATED             LATESTREADY               READY   REASON
service.serving.knative.dev/loan-portal   http://loan-portal.loan-knative.knative.localhost   loan-portal-sha-aaaaaaa   loan-portal-sha-aaaaaaa   True

NAME                                                   CONFIG NAME   GENERATION   READY   REASON   ACTUAL REPLICAS   DESIRED REPLICAS
revision.serving.knative.dev/loan-portal-sha-aaaaaaa   loan-portal   1            True             1                 1
```

http://loan-portal.loan-knative.knative.localhost:8080/ を開きます(`URL` の表示にはポートが付いていませんが、勉強会の Gateway は 8080 番です)。

作ったのは Knative の Service 1 つ(`scripts/knative-app.sh`)だけですが、Knative が次のものを作っています。

```bash
kubectl -n loan-knative get deployment,httproute,pods
```

Pod のコンテナは 2 つです。1 つは portal、もう 1 つは Knative の `queue-proxy` で、同時に処理しているリクエストの数を数えています。

## 3. Pod が 0 台になるのを見る

ブラウザのタブを閉じて、1 分ほど待ちます。

```bash
kubectl -n loan-knative get pods -w   # Terminating になって消える(Ctrl+C で終わる)
```

もう一度呼ぶと、Pod が起動してから応答が返ります。

```bash
U=http://loan-portal.loan-knative.knative.localhost:8080
curl -s -o /dev/null -w '%{http_code} %{time_total}s\n' $U/api/hello
curl -s -o /dev/null -w '%{http_code} %{time_total}s\n' $U/api/hello
```

```
200 3.385555s
200 0.030777s
```

1 回目は、`activator` がリクエストを預かって、Pod の起動を待っています(コールドスタート)。たまにしか使わない社内の画面や、検証用の環境に向いています。起動の遅いアプリや、いつも速く応答する必要があるアプリでは、`autoscaling.knative.dev/min-scale: "1"` で最低 1 台を残します。

## 4. 新しいリビジョンを、誰にも出さずに入れる

Knative では、イメージや設定を変えるたびに、新しい**リビジョン**ができます。古いリビジョンも残ります。何も指定しないと、新しいリビジョンに 100% を送ります。先に、いまのリビジョンに固定します。

```bash
kubectl -n loan-knative patch ksvc loan-portal --type merge -p '
spec:
  traffic:
    - { revisionName: loan-portal-sha-aaaaaaa, percent: 100, tag: current }
    - { latestRevision: true, percent: 0, tag: next }
'
```

Ch8-1 と Ch8-2 で作った、別のバージョンのイメージを入れます。

```bash
make knative-app TAG=sha-bbbbbbb
make traffic BASE_URL=$U COUNT=20
```

```
     20 sha-aaaaaaa
```

新しいリビジョンには、まだ送られていません。タグ `next` を付けたので、確認する人は、次のどちらかで新しいリビジョンを使えます。

```bash
# タグの URL
make traffic BASE_URL=http://next-loan-portal.loan-knative.knative.localhost:8080 COUNT=10
# ヘッダー
make traffic BASE_URL=$U COUNT=10 HEADER="Knative-Serving-Tag: next"
```

どちらも `10 sha-bbbbbbb` になります。

## 5. 割合を変える

```bash
kubectl -n loan-knative patch ksvc loan-portal --type merge -p '
spec:
  traffic:
    - { revisionName: loan-portal-sha-aaaaaaa, percent: 80, tag: current }
    - { revisionName: loan-portal-sha-bbbbbbb, percent: 20, tag: next }
'
make traffic BASE_URL=$U
```

```
     77 sha-aaaaaaa
     23 sha-bbbbbbb
```

`percent` を `0` と `100` にすれば切り替え、元の値にすれば戻し、です。リビジョンは残っているので、戻すときにイメージを作り直したり、設定を探したりする必要はありません。

## Argo Rollouts との比べ方

| | Argo Rollouts(Ch8-1、Ch8-2) | Knative Serving |
|---|---|---|
| 変えるもの | いまの Deployment を Rollout に替える。ほかはそのまま | アプリを Knative の Service として書き直す |
| 段階を進めるもの | コントローラー(段階、待ち時間、自動の判定) | 人か、別の仕組み(`traffic` を書き換える) |
| 新しいバージョンの指定 | HTTPRoute のヘッダーのルール、preview の Service | リビジョンのタグ(URL とヘッダー) |
| Pod の増減 | 別に HPA などを使う | リクエストの数に合わせて自動(0 台まで) |
| 向いているもの | すでに Kubernetes で動いているアプリ | HTTP で呼ばれる、状態を持たないアプリ。アプリチームに Kubernetes の細かい設定をさせたくないとき |

Kafka からイベントを受け取る status と notification は、リクエストが来なくても動いている必要があるので、そのままでは Knative の Service に向きません。イベントを HTTP で届ける仕組み(Knative Eventing)と組み合わせると使えるようになります。

## 後片付け

Knative は、残しておくとメモリを約 0.6 GB 使うので、消しておきます。

```bash
make undeploy-knative
```

## うまくいかないとき

| 症状 | 原因 | 対処 |
|---|---|---|
| `READY` が `Unknown`、`REASON` が `IngressNotConfigured` のまま | HTTPRoute の準備中。作った直後は数秒かかる | 続くときは `kubectl -n knative-serving logs deploy/net-gateway-api-controller` を見る |
| リビジョンが `ContainerMissing` や `RevisionFailed` になる | イメージが見つからない。Knative は、先にレジストリでタグを digest に変換するので、レジストリに無いイメージ(手元でクラスターに入れただけのもの)は使えない | `kubectl -n loan-knative describe revision` でエラーを確かめ、レジストリにあるタグを指定する |
| `make knative-app` が `Saw the following changes without a name change` というエラーで失敗する | 同じタグ(同じリビジョンの名前)のまま、ほかの設定を変えた。リビジョンは、作った後に中身を変えられない | 別のタグを使うか、`kubectl -n loan-knative delete ksvc loan-portal` で消して作り直す |

## 補足

- **入口の実装**: Knative の入口の実装には、Kourier、net-istio、net-gateway-api などがあります。この教材では、Ch2-2 の Gateway をほかのアプリと共有できる net-gateway-api を使います。net-gateway-api は Knative の中で Beta の位置付けです。公式の確認済みの Istio は 1.28 ですが、勉強会の環境(Istio 1.32、ambient)でこの節の手順が動くことを確かめています。
- **GitOps で使うとき**: Knative の Service もマニフェストなので、環境リポジトリに置けます。そのときは `traffic` も Git に書き、割合の変更を PR にします。
