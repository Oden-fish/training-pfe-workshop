# Ch5-1. Crossplane とプラットフォームの API を入れる

Ch4 までは、アプリの chart がデータサービス(PostgreSQL、Kafka、Valkey)も一緒に作っていました。アプリチームは、CloudNativePG や Strimzi の書き方まで知っている必要があります。

Ch5 では、データサービスを**プラットフォームの API** として切り出します。アプリチームは「DB がほしい」「このトピックがほしい」とだけ書き、どこにどう作るかはプラットフォームチームが決めます。その仕組みに Crossplane を使います。

```
アプリチーム                              プラットフォームチーム
環境リポジトリ                            training-pfe-platform-apis(API の定義と作り方)
  envs/dev/infrastructure.yaml              Database      → CloudNativePG の Cluster
    Database      loan-db    ─────────▶     KeyValueStore → Valkey の Deployment と Service
    KeyValueStore loan-cache                MessageBroker → Strimzi の Kafka と KafkaTopic
    MessageBroker loan-broker
```

| 節 | 内容 |
|---|---|
| Ch5-1(この節) | Crossplane と、プラットフォームの API を入れる |
| [Ch5-2](02-try-xr.md) | API を使って、DB と Kafka を作ってみる |
| [Ch5-3](03-environments.md) | 環境のデータサービスを、chart から API に切り替える |
| [Ch5-4](04-platform-api-release.md) | プラットフォームの API を変更して、リリースする |
| [Ch5-5](05-cloud-compositions.md) | クラウド(AWS、Google Cloud)の Composition を読む |

## 前提

- Ch4 の状態(Argo CD と、dev / staging / production の 3 つの環境)。
- メモリ: Crossplane が約 0.3 GB を使います。Ch5-3 で環境を切り替える間は、その環境のデータサービスが一時的に 2 組になります(1 環境あたり約 1.3 GB 増える)。環境は 1 つずつ切り替えてください。

## 1. Crossplane を入れる

`training-pfe-workshop` の Dev Container で実行します。Crossplane 本体は、Istio や CloudNativePG と同じく `make` で入れます。

```bash
make crossplane
kubectl get pods -n crossplane-system   # crossplane と crossplane-rbac-manager が Running
```

> Ch5 で使う `crossplane` コマンド(CLI)は、このリポジトリの最新の Dev Container に入っています。`git pull` の後に、VS Code のコマンドパレットで **Dev Containers: Rebuild Container** を実行してください。

## 2. Argo CD の設定を更新する

Argo CD に、プラットフォームの API の状態(準備ができたか)を判断する方法を教えます。これが無いと、Argo CD は DB の準備ができる前に「できた」と見なしてしまいます(Ch5-3 で使います)。

```bash
make argocd   # 設定を入れ直す。動いている環境はそのまま
```

## 3. プラットフォームの API を入れる

プラットフォームの API は、`training-pfe-platform-gitops` で管理しています。Ch4 で作った root の Application(`platform`)を、もう一度作り直します。

```bash
make gitops   # 「プラットフォームの API(Crossplane): true」と表示される
```

`make gitops` は、クラスターに Crossplane が入っているかを調べ、入っていればプラットフォームの API も Argo CD に入れさせます。Argo CD が `training-pfe-platform-gitops` の `bootstrap/` から次の 2 つを作ります。

| リソース | 内容 |
|---|---|
| `Configuration` `platform-apis` | プラットフォームの API のパッケージ(OCI レジストリにある)。バージョンは `bootstrap/values.yaml` の `platformApis.version` |
| `ClusterRole` `platform-apis:aggregate-to-crossplane` | Crossplane に、CloudNativePG や Strimzi のリソースを作る権限を与える |

1〜2 分待ってから確かめます。

```bash
make platform-apis
```

```
NAME                                              INSTALLED   HEALTHY   PACKAGE                                        AGE
configuration.pkg.crossplane.io/platform-apis     True        True      docker.io/<namespace>/platform-apis:v0.1.0      1m

NAME                                                                    INSTALLED   HEALTHY   PACKAGE   AGE
function.pkg.crossplane.io/crossplane-contrib-function-auto-ready      True        True      ...
function.pkg.crossplane.io/crossplane-contrib-function-go-templating   True        True      ...

NAME                                  ESTABLISHED   OFFERED   AGE
databases.platform.example.com        True                    1m
keyvaluestores.platform.example.com   True                    1m
messagebrokers.platform.example.com   True                    1m
```

パッケージを 1 つ入れるだけで、Crossplane が API の定義と作り方、それが使う関数(function)まで入れます。

## 4. 用語

`training-pfe-platform-apis` を GitHub で開き、`apis/database/` を見てください。

| 用語 | ファイル | 内容 |
|---|---|---|
| XRD(CompositeResourceDefinition) | `definition.yaml` | API の定義。アプリチームが書ける項目(`size`、`databaseName`)と、返す情報(`status.connection`)。Kubernetes に新しいリソースの種類(`Database`)が増える |
| Composition | `composition-local.yaml` | API の作り方。`Database` から CloudNativePG の `Cluster` を作る。「どこに作るか」ごとに用意できる(ここでは同じクラスターに作る `local`) |
| 関数(Function) | `composition-local.yaml` の `pipeline` | Composition の処理。`function-go-templating` は Helm と同じ書き方のテンプレートでリソースを作り、`function-auto-ready` は作ったリソースの準備ができたら XR を Ready にする |
| XR(composite resource) | (Ch5-2 で作る) | アプリチームが書く、API の実体。`Database` や `MessageBroker` のリソース |
| Configuration | `apis/crossplane.yaml` | XRD と Composition をまとめたパッケージ。依存する関数とそのバージョンも書く |

kubectl で API の説明を見られます。

```bash
kubectl explain database.spec
kubectl explain messagebroker.spec.topics
```

## 補足

- **書籍との違い**: 書籍では、Helm の Provider(provider-helm)で Bitnami の chart を入れていました。Crossplane v2 からは、Composition が任意の Kubernetes のリソース(CloudNativePG の `Cluster` など)を直接作れるので、Provider を使っていません。また、書籍の `Database`(SQL とキーバリューを Composition のラベルで選ぶ)を、`Database` と `KeyValueStore` に分けています。種類によって返す接続情報の形が違うためです。
- **Crossplane の権限**: Crossplane は、XR や Crossplane のリソース以外を作るには、権限を与えられている必要があります。権限はパッケージに入れられない(入れたパッケージが勝手に権限を広げないようにするため)ので、クラスターの設定として `training-pfe-platform-gitops` に置いています。
