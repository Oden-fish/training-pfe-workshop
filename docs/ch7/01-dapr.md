# Ch7-1. Dapr で、アプリから Kafka と Valkey の接続を外す

Ch5 と Ch6 では、データサービス(DB、キャッシュ、Kafka)を、プラットフォームの API で作れるようにしました。Ch7 では、アプリの側に目を向けます。**アプリがデータサービスを使うときの共通の仕組みを、プラットフォームが提供します。**

これまでのアプリは、Kafka や Valkey のクライアントのライブラリを持ち、接続先(`KAFKA_BOOTSTRAP_SERVERS` など)を知っていました。Dapr を使うと、アプリは隣で動く Dapr のサイドカー(`daprd`)に HTTP か gRPC で頼むだけになります。アプリが知っているのは **Component の名前**(`loan-pubsub`、`loan-statestore`)だけで、その先が Kafka なのか、別のメッセージングのサービスなのかは、プラットフォームが Component の定義で決めます。

```
これまで(Kafka に直接つなぐ)              Dapr を使う

application ──Kafka のクライアント──▶ Kafka     application ─HTTP─▶ daprd ─┐
status      ◀─Kafka のクライアント─── Kafka                              │ Component loan-pubsub(pubsub.kafka)
            ──Redis のクライアント──▶ Valkey    status ◀─HTTP── daprd ◀──┤
notification◀─Kafka のクライアント─── Kafka            ─HTTP─▶ daprd ──▶ Component loan-statestore(state.redis)→ Valkey
                                                notification ◀─ daprd ◀──┘
```

| 節 | 内容 |
|---|---|
| Ch7-1(この節) | Dapr を入れて、dev 環境のアプリを Dapr 経由に切り替える |
| [Ch7-2](02-feature-flags.md) | 機能フラグ(OpenFeature と flagd)で、アプリの動きを環境ごとに変える |

## 前提

- Ch5 の状態(dev 環境が Argo CD で動いていて、環境リポジトリの PR で変えられる)。Ch6 の開発環境は使いません。
- アプリと chart が、Ch7 の機能が入ったバージョンになっていること。各リポジトリの `main` に入ると、CI が dev 環境に自動で出します(Ch4-4)。`make environments` で、dev のイメージのタグと chart のバージョンが新しくなっていることを確かめてください。
- メモリ: Dapr の制御プレーン(Pod 3 つ)と、サイドカー 3 つで、メモリの requests が約 0.3 GB 増えます。

> **Dapr を使うかどうかは、環境ごとに選べます。** chart の値 `dapr.enabled`(既定は `false`)で切り替えます。`false` のときは、これまでどおり Kafka と Valkey に直接つなぎます。各サービスは両方の実装を持っていて、環境変数で切り替えます(後述)。

## 1. Dapr を入れる

Dapr の制御プレーン(サイドカーを Pod に入れる injector、Component を配る operator、サイドカーどうしの mTLS の証明書を出す sentry)を入れます。クラスターに 1 つあればよく、名前空間 `dapr-system` に入ります。`training-pfe-workshop` の Dev Container で実行します。

```bash
git pull
make dapr          # 2 分ほどかかる
make dapr-status
```

```
NAME                                     READY   STATUS    RESTARTS   AGE
dapr-operator-64675f757f-hpl4s           1/1     Running   0          2m
dapr-sentry-9c7645fc7-5jvkg              1/1     Running   0          2m
dapr-sidecar-injector-85c48b8b99-zv72m   1/1     Running   0          2m

No resources found
```

Dapr の機能のうち、与信審査アプリが使うのは **pub/sub**(イベントの送受信)と **状態管理**(state store)だけです。actor と workflow は使わないので、それらに要る placement と scheduler(etcd を 3 台動かします)は入れていません(`cluster/dapr/values.yaml`)。

## 2. dev 環境を Dapr に切り替える

環境リポジトリ(`training-pfe-loan-screening-environments`)で、`envs/dev/values.yaml` に次の 2 行を足します。

```yaml
dapr:
  enabled: true
```

PR を出して、マージします。

```bash
git switch -c feature/dev-dapr
git commit -am "feat: dev のアプリを Dapr 経由にする"
git push -u origin feature/dev-dapr
gh pr create --fill
gh pr merge --squash --delete-branch
```

1〜2 分で、Argo CD が反映します。application、status、notification の Pod が作り直され、コンテナが 2 つ(アプリと `daprd`)になります。portal は Kafka も Valkey も使わないので、そのままです。

```bash
kubectl -n loan-screening-dev get pods
```

```
NAME                                         READY   STATUS    RESTARTS   AGE
loan-application-service-68f84b549-ljnp8     2/2     Running   0          1m
loan-notification-service-5566b67659-4hflp   2/2     Running   0          1m
loan-portal-service-6dcf885495-gtjmc         1/1     Running   0          1h
loan-status-service-54fd67b584-wmv2n         2/2     Running   0          1m
(略)
```

chart が作った Component と Subscription を確かめます。

```bash
make dapr-status
```

```
(略)
NAMESPACE            NAME                                        AGE
loan-screening-dev   component.dapr.io/loan-pubsub               1m
loan-screening-dev   component.dapr.io/loan-statestore           1m

NAMESPACE            NAME                                                  AGE
loan-screening-dev   subscription.dapr.io/loan-status-service-events       1m
```

通しで確かめます。表示は Ch2 と同じですが、イベントは Dapr を通って届いています。

```bash
make smoke BASE_URL=http://dev.localhost:8080
```

```
OK: ポータルから 3 つのバックエンドに接続できる
OK: イベントを送った(smoke-1797572530-24338)
OK: loan-status-service がイベントを受け取った(Kafka → Valkey)
OK: loan-notification-service がメールを送った(Kafka → Mailpit)
```

## 3. 何が変わったか

### Pod の設定

chart は、`dapr.enabled: true` のとき、次のように Pod を変えます。

| | Kafka に直接つなぐとき | Dapr を使うとき |
|---|---|---|
| Pod の annotation | なし | `dapr.io/enabled: "true"`、`dapr.io/app-id`(サービスの名前)、`dapr.io/app-port` など。injector がこれを見て `daprd` を入れる |
| application の環境変数 | `SPRING_KAFKA_BOOTSTRAP_SERVERS` | `SPRING_PROFILES_ACTIVE=dapr`、`LOAN_EVENTS_PUBSUB_NAME=loan-pubsub` |
| status の環境変数 | `KAFKA_BOOTSTRAP_SERVERS`、`QUARKUS_REDIS_HOSTS` | `QUARKUS_PROFILE=prod,dapr`、`LOAN_DAPR_STATE_STORE=loan-statestore` |
| notification の環境変数 | `KAFKA_BOOTSTRAP_SERVERS` | `LOAN_MESSAGING=dapr`、`DAPR_PUBSUB_NAME=loan-pubsub` |

Dapr を使うとき、アプリの環境変数には Kafka と Valkey の接続先がありません。接続先は Component(`kubectl -n loan-screening-dev get component loan-pubsub -o yaml`)にだけ書かれています。

### Dapr の使い方は 3 通り

3 つのサービスは、それぞれ違うやり方で Dapr を使っています。どれも Dapr の正式な使い方で、言語やフレームワークの事情で選びます。

| サービス | やり方 | コード |
|---|---|---|
| application(Spring Boot) | Dapr の Spring Boot starter の `DaprClient` で、イベントを送る | `DaprHelloEventPublisher.java` |
| status(Quarkus) | SDK を使わず、Dapr の HTTP API(`http://localhost:3500/v1.0/state/...`)を REST Client で呼ぶ。購読は **Subscription のリソース**で宣言する(宣言的な購読) | `DaprHelloStore.java`、`DaprEventResource.java`、chart の `templates/dapr.yaml` |
| notification(Go) | Dapr の Go SDK で、購読する topic と受け取る関数を、起動のときにアプリが Dapr に伝える(プログラムによる購読) | `internal/event/dapr.go` |

> status で SDK を使わないのは、Quarkus の Dapr の拡張(quarkus-dapr)が、このアプリの Quarkus のバージョンにまだ対応していないためです。Dapr の API は HTTP なので、SDK が無くても使えます。

### イベントは CloudEvents の形で届く

Dapr は、送るイベントを [CloudEvents](https://cloudevents.io/) の形(`id`、`type`、`source`、`data` など)で包みます。application は、イベントの `type` を `loan.hello.v1` にして送っています。受け取る側は、`type` を見て、どのエンドポイントに届けるかを決めます。status の Subscription には、次のルールがあります。

```yaml
routes:
  rules:
    - match: event.type == "loan.hello.v1"
      path: /dapr/events/hello
```

どのルールにも当てはまらないイベントは、アプリに届かずに捨てられます。今後、申込や審査結果のイベントが増えたときは、ルールを足していきます。

### 状態は Dapr の state store に置く

status は、受け取ったイベントの数と最後のイベントを、Dapr の state store に置きます。同時に数を増やしても数え漏れが無いように、ETag(楽観的な排他制御)を使っています。Valkey の中を見ると、キーの名前に app-id が付いています。

```bash
kubectl -n loan-screening-dev exec deploy/loan-cache -- valkey-cli keys '*'
```

```
hello:count                              ← Kafka に直接つなぐときのキー
hello:last-event
loan-status-service||hello-count         ← Dapr を使うときのキー(<app-id>||<キー>)
loan-status-service||hello-last-event
```

キーが違うので、Dapr に切り替えると、画面に出るイベントの数は切り替える前と別に数えます。

## 4. 読めないメッセージを送ってみる

Kafka には、どのアプリからでもメッセージを書けます。CloudEvents の形でないメッセージが topic に入ったときの動きを見ます。

```bash
echo 'plain-text-not-cloudevent' | kubectl -n loan-screening-dev exec -i loan-broker-loan-broker-pool-0 -- \
  /opt/kafka/bin/kafka-console-producer.sh --bootstrap-server localhost:9092 --topic loan-application-events
kubectl -n loan-screening-dev logs deploy/loan-status-service -c daprd -f   # Ctrl+C で終わる
```

```
level=error msg="error deserializing cloud event in pubsub loan-pubsub and topic loan-application-events: invalid character 'p' looking for beginning of value"
level=error msg="error deserializing cloud event in pubsub loan-pubsub and topic loan-application-events: invalid character 'p' looking for beginning of value"
level=error msg="error deserializing cloud event in pubsub loan-pubsub and topic loan-application-events: invalid character 'p' looking for beginning of value"
level=error msg="Too many failed attempts at processing Kafka message: loan-application-events/0/8 [key=]. Error: invalid character 'p' looking for beginning of value."
```

`daprd` は 5 秒おきに 3 回試し、あきらめて次のメッセージに進みます。回数は Component の `backOffMaxRetries` で決めています。Dapr の既定は「無制限」で、そのままだと、読めないメッセージ 1 つで、その後のイベントがすべて止まります。

> 回数を制限すると、一時的な障害(例えば Valkey が止まっている間)に届いたイベントも、3 回で捨てられます。本番では、捨てる代わりに別の topic(dead letter topic)に送って後から調べられるようにするのが普通です。

## 5. 元に戻す

Ch4-3 と同じく、PR を revert します。Pod が作り直され、コンテナが 1 つに戻ります。Kafka の consumer group の名前は、Dapr を使うときも使わないときも同じ(サービスの名前)なので、切り替えたときにイベントを読み直したり、読み飛ばしたりはしません。

Ch7-2 は、どちらの状態でも進められます。

## うまくいかないとき

| 症状 | 原因 | 対処 |
|---|---|---|
| Argo CD の同期が、`Component`(`dapr.io`)の CRD が見つからないというエラーで失敗する | Dapr を入れていない | `make dapr` を実行してから、Argo CD の画面で **SYNC** を押す |
| Pod が `1/2` のまま、`daprd` が `CrashLoopBackOff` | `daprd` が Component を読めずに終了している | `kubectl -n loan-screening-dev logs <Pod> -c daprd --previous` の最後の `level=fatal` を見る |
| 切り替えた直後に、`daprd` のログに `The provider group protocol type is incompatible with the other members` が出る | 古い Pod(Kafka に直接つなぐ)と新しい Pod が、同じ consumer group に同時にいる | 古い Pod が消えると止まる(数秒)。続くときは、古い Pod が残っていないかを見る |
| イベントが status に届かない | Subscription が無い、またはルールに合っていない | `kubectl -n loan-screening-dev get subscription loan-status-service-events -o yaml` と、送ったイベントの `type` を確かめる |

## 補足

- **Istio(ambient)と Dapr**: この名前空間の Pod の通信は Istio の ztunnel が mTLS で暗号化し、Dapr もサイドカーと制御プレーンの間を自分の mTLS で暗号化します。この組み合わせは Dapr の公式のドキュメントには書かれていませんが、勉強会の環境(Istio ambient の名前空間)で動くことを確かめています。
- **バージョン**: アプリの Dapr の SDK は、クラスターの Dapr(`versions.env` の `DAPR_VERSION`)とマイナーバージョンをそろえています。Dapr を上げるときは、SDK も上げます。
- **Component の差し替え**: Component の `type` を変えると(例えば `pubsub.kafka` を、クラウドのメッセージングのサービスに)、アプリを変えずに接続先を変えられます。どの環境で何を使うかは、プラットフォームチームが chart の `templates/dapr.yaml` で決めています。
