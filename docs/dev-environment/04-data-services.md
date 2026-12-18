# 4. データサービスを使った動作確認

PostgreSQL、Valkey(Redis 互換)、Kafka を使う API を、開発環境でどのように確認するかをまとめます。

## 4.1 方針

動作確認は次の 3 段階で行います。開発者が手元で行うのは段階 1 と 2 です。

| 段階 | 何を確認するか | 依存サービス | 他のサービス | 道具 |
|---|---|---|---|---|
| 1. 自動テスト | クラスやモジュールの動作、DB やメッセージングとのやり取り | Testcontainers がテストごとに起動 | 模擬(WireMock、httptest、MSW) | `make test`(3.7) |
| 2. ローカルでの起動 | 1 つのサービスの API を、実際に呼んで確認する | `compose.yaml` で起動 | 模擬(WireMock)またはイベントを手で送る | `make deps-up`、`make run`、`.http` ファイル、`make conformance` |
| 3. クラスター上 | 複数のサービスを連携させた動作 | KinD 上の CNPG / Valkey / Strimzi | 本物 | 勉強会の Ch2 以降の手順 |

原則:

- **ローカルで起動するのは「自分のサービス + その依存サービス」だけにする。** 他のサービスは模擬で代用し、サービス間の連携は段階 3(KinD)で確認します。すべてのサービスを compose で起動する構成は作りません。本番に近い構成はプラットフォームが KinD で提供するので、二重に管理しないためです。
- **ミドルウェアは公式のイメージを使う。** PostgreSQL は `postgres`、Valkey は `valkey/valkey`、Kafka は `apache/kafka` です。メジャーバージョンはクラスター側(CNPG / Valkey / Strimzi)と合わせます。
- **データは使い捨てにする。** `compose.yaml` では永続化の volume を使いません。`make deps-down` で消え、`make deps-up` で空の状態から始まります。
- **DB のスキーマはアプリが作る。** Flyway のマイグレーションを、アプリの起動時に適用します。DB の初期化スクリプトは使いません。ローカルでもクラスターでも同じ手順でスキーマができるようにするためです。
- **Kafka のトピックは `make deps-up` で作る。** トピック名はクラスター(Strimzi の `KafkaTopic`)と同じにします。
- **イベントは CloudEvents の形式にする。** Kafka のメッセージのヘッダーに `ce_type` などの属性を入れる binary モードを使います。

## 4.2 ポートと接続情報

どのリポジトリの `compose.yaml` も、同じポートと同じ接続情報を使います。各アプリの設定の既定値はこの表の値になっているので、`make deps-up` のあとに `make run` するだけで接続できます。

**依存サービス**

| サービス | 接続先 | 接続情報(ローカル専用) | 使うリポジトリ |
|---|---|---|---|
| PostgreSQL | `localhost:5432` | DB `loan`、ユーザー `loan`、パスワード `loan` | application |
| Valkey | `localhost:6379` | パスワードなし | status |
| Kafka | `localhost:9092` | 認証なし(PLAINTEXT) | application、status、notification |
| WireMock | `localhost:8089` | 管理 API は `/__admin` | application(信用情報機関の模擬)、portal(バックエンドの模擬) |
| Mailpit | SMTP `localhost:1025`、画面 `localhost:8025` | 認証なし | notification |
| flagd | `localhost:8013`(gRPC) | 認証なし。フラグの定義は各リポジトリの `dev/flags/flags.json` | application、notification、portal(Ch7 の機能フラグ) |

**アプリ**

| リポジトリ | ポート |
|---|---|
| loan-application-service | 8081 |
| loan-status-service | 8082 |
| loan-notification-service | 8083 |
| bespoke-dev-portal-service | 8084 |
| dora-metrics-service | 8085 |
| loan-portal-service | 3000 |

- 依存サービスのポートは、すべてのリポジトリで共通です。そのため **依存サービスは、同時に 1 つのリポジトリの分だけ起動してください。** 別のリポジトリに移るときは、先に `make deps-down` を実行します。
- 依存サービスのポートは `127.0.0.1` にだけ公開しているので、サーバーの外からは接続できません(2.8 を参照)。
- 接続情報はローカル専用の固定値です。クラスター上では、CNPG などが作る Secret から読み込みます。

## 4.3 compose.yaml

`loan-application-service` の例です。イメージのタグは例で、実際の値は `versions.env` に合わせます。

```yaml
name: loan-application-deps

services:
  postgres:
    image: docker.io/library/postgres:19.0
    environment:
      POSTGRES_DB: loan
      POSTGRES_USER: loan
      POSTGRES_PASSWORD: loan
    ports:
      - "127.0.0.1:5432:5432"
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U loan -d loan"]
      interval: 5s
      retries: 20

  kafka:
    # 単一ノードの KRaft で起動する。既定の設定で localhost:9092 を広告する
    image: docker.io/apache/kafka:4.3.2
    ports:
      - "127.0.0.1:9092:9092"
    healthcheck:
      test: ["CMD-SHELL", "/opt/kafka/bin/kafka-broker-api-versions.sh --bootstrap-server localhost:9092 > /dev/null 2>&1"]
      interval: 5s
      retries: 30

  credit-bureau:
    # 信用情報機関の API の模擬。スタブは dev/wiremock/ に置く
    image: docker.io/wiremock/wiremock:3.13.2
    ports:
      - "127.0.0.1:8089:8080"
    volumes:
      - ./dev/wiremock:/home/wiremock:ro
```

> `apache/kafka` のイメージは、`KAFKA_` で始まる環境変数を 1 つでも指定すると、既定の設定が使われなくなります。設定を変えたいときは、リスナーなどの必要な設定をすべて指定してください。

他のリポジトリの依存サービス:

| リポジトリ | compose.yaml に入れるもの |
|---|---|
| loan-status-service | `valkey`(`docker.io/valkey/valkey:9.2.1`)、`kafka` |
| loan-notification-service | `kafka`、`mailpit`(`docker.io/axllent/mailpit:v1.34.1`) |
| loan-portal-service | `wiremock`(バックエンド 3 サービスの API の模擬。1 つの WireMock で、パスの先頭(`/loan-application/...`、`/loan-status/...`、`/loan-notification/...`)でサービスを分ける) |
| bespoke-dev-portal-service | なし(KinD を使う。4.8 を参照) |
| dora-metrics-service | なし(保存先が決まったら追加する) |

## 4.4 依存サービスの起動と停止

```bash
make deps-up     # 起動して、healthcheck が通るまで待ち、Kafka のトピックを作る
make deps-ps     # 状態を確認する
make deps-logs   # ログを見る
make deps-down   # 停止して、データも消す
```

中身は次のとおりです。

```bash
# deps-up
docker compose up -d --wait
docker compose exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 \
  --create --if-not-exists --topic loan-application-events --partitions 1 --replication-factor 1

# deps-down
docker compose down -v
```

## 4.5 アプリの起動と API の呼び出し

```bash
make run
```

Spring Boot の DevTools、Quarkus の dev mode、`next dev` は、ソースを保存すると自動で反映されます。Go は `make run` を再実行します。

> Spring Boot の Docker Compose 連携(`spring-boot-docker-compose`)は使わず、Quarkus の dev mode の Dev Services(依存サービスの自動起動)は無効にしています。どの言語でも `make deps-up` で起動した同じ依存サービスを使うためです。Quarkus の Dev Services は、テスト(`make test`)のときだけ使います。

### API の呼び出し

各リポジトリの `api/` に、動作確認用の `.http` ファイルを置いています。VS Code で開くと、リクエストの上に表示される **Send Request** をクリックするだけで API を呼べます(REST Client の拡張機能。Dev Container に入っています)。

```http
### 融資の申込
POST http://localhost:8081/applications
Content-Type: application/json

{
  "applicantName": "審査 太郎",
  "annualIncome": 6000000,
  "requestedAmount": 3000000,
  "loanPurpose": "車の購入"
}

### 審査結果の登録(承認)
POST http://localhost:8081/applications/{{applicationId}}/decision
Content-Type: application/json

{ "decision": "APPROVED", "reviewer": "reviewer01" }
```

`curl` でも同じように呼べます。API の一覧は、各サービスが公開している OpenAPI の定義(場所は各リポジトリの README を参照)で確認できます。

### PC のブラウザで開く

アプリ、Swagger UI、Mailpit の画面などは、VS Code の **ポート転送** で PC のブラウザから開きます。

- Dev Container の中で起動したアプリのポートは、VS Code が自動で転送します。通知の **Open in Browser** から開けます。
- `compose.yaml` で起動したサービス(Mailpit の 8025 など)は、`devcontainer.json` の `forwardPorts` に書いてあります。書いていないものは、**PORTS** ビューの **Forward a Port** から追加します。

## 4.6 データの確認

依存サービスの中身は、それぞれのコンテナに入っている CLI で確認します。よく使うものは `make` のターゲットにしています。

### PostgreSQL

```bash
make psql
# = docker compose exec postgres psql -U loan -d loan
```

```sql
\dt
SELECT id, status, requested_amount, created_at FROM loan_application ORDER BY created_at DESC LIMIT 5;
```

### Valkey

```bash
make valkey-cli
# = docker compose exec valkey valkey-cli
```

```
SCAN 0 MATCH status:* COUNT 100
GET status:<申込 ID>
```

### Kafka(イベントを見る)

```bash
make kafka-consume
# = docker compose exec kafka /opt/kafka/bin/kafka-console-consumer.sh \
#     --bootstrap-server localhost:9092 --topic loan-application-events \
#     --from-beginning --formatter-property print.headers=true
```

> この教材で使う Kafka 4.3 のコンソールツールでは、`--property` は非推奨です。consumer は `--formatter-property`、producer は `--reader-property` を使います。

ヘッダーに `ce_type`、`ce_source`、`ce_id` などの CloudEvents の属性が、値にイベントのデータ(JSON)が表示されます。

### Kafka(イベントを送る)

イベントを受け取る側のサービス(status、notification)は、イベントを手で送って確認します。各リポジトリの `dev/events/` に、サンプルのイベントを置いています。

```bash
make kafka-publish EVENT=dev/events/application-approved.txt
```

サンプルのファイルは、1 行が 1 件のイベントです。ヘッダーと値をタブで区切ります(`kafka-console-producer.sh --reader-property parse.headers=true` の形式)。

```
ce_specversion:1.0,ce_type:loan.application.approved.v1,ce_source:/loan-application-service,ce_id:evt-0001,content-type:application/json	{"applicationId":"A-0001","decision":"APPROVED"}
```

## 4.7 API の conformance テスト

起動中のアプリが OpenAPI の定義どおりに動くかを、自動で確認します。

```bash
make deps-up
make run          # 別のターミナルで
make conformance
```

`make conformance` は、Portman で OpenAPI の定義から Postman のコレクションを生成し、Newman で起動中のアプリに対して実行します。CI でも同じターゲットを使います。

## 4.8 リポジトリごとの確認の流れ

| リポジトリ | 確認の流れ |
|---|---|
| loan-application-service | `make deps-up` → `make run` → `.http` で申込を登録 → `make psql` で行ができたことを確認 → `make kafka-consume` で `submitted` のイベントを確認 → 審査結果を登録 → `approved` / `rejected` のイベントを確認。信用情報機関の応答は `dev/wiremock/` のスタブを差し替えて変える(例: 延滞ありの応答にすると否決になる) |
| loan-status-service | `make deps-up` → `make run` → `make kafka-publish` で `approved` のイベントを送る → `.http` で審査状況を照会して `APPROVED` が返ることを確認 → `make valkey-cli` でキーを確認 |
| loan-notification-service | `make deps-up` → `make run` → `make kafka-publish` でイベントを送る → Mailpit の画面(8025)で通知のメールを確認 |
| loan-portal-service | `make deps-up`(WireMock がバックエンドの API を模擬)→ `make run` → ブラウザで 3000 を開いて画面を確認。応答のパターン(承認、否決、エラー)は WireMock のスタブで切り替える |
| bespoke-dev-portal-service | KinD のクラスターと Crossplane が必要。勉強会の Ch6 の手順でクラスターを用意してから `make run`(`~/.kube/config` を使って接続する) |
| dora-metrics-service | `make run` → `curl` で CloudEvents(HTTP の binary モード)を送る → 集計の API で結果を確認 |

`dora-metrics-service` にイベントを送る例:

```bash
curl -X POST http://localhost:8085/events \
  -H 'ce-specversion: 1.0' \
  -H 'ce-type: dev.cdevents.pipelinerun.finished.0.2.0' \
  -H 'ce-source: /tekton/loan-application-service' \
  -H 'ce-id: test-0001' \
  -H 'content-type: application/json' \
  -d @dev/events/pipelinerun-finished.json
```

(イベントの種類と形式は、CDEvents の仕様に合わせて実装のときに確定します。)

## 4.9 複数のサービスを連携させるとき

申込 → 審査 → 状況の照会 → 通知、のようにサービスをまたぐ動作は、KinD のクラスター上で確認します(勉強会の Ch2 以降)。Dev Container から `kubectl` で KinD を操作できるので、自分のサービスのイメージだけを作り直してクラスターに載せ、ほかのサービスはリリース済みのイメージを使う、という確認ができます。手順は [Ch2-4](../ch2/04-deploy-app.md) を参照してください。
