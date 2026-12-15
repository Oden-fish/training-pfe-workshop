# Ch5-5. クラウドの Composition を読む

Ch5-2〜5-4 では、データサービスを同じクラスターに作る Composition(`*-local`)だけを使いました。プラットフォームの API の利点は、**アプリチームが書くものを変えずに、作り方だけを差し替えられる**ことです。この節では、`Database` を AWS(RDS)と Google Cloud(Cloud SQL)で作る Composition を読み、その仕組みを確かめます。

> この節は読むだけです。KinD ではクラウドの DB を作りません(アカウントと費用が要るため)。

```
アプリチーム                    プラットフォームチーム
Database loan-db                databases-local  → CloudNativePG の Cluster(KinD。勉強会で使う)
  size: small        ────────▶  databases-aws    → RDS for PostgreSQL の Instance
  databaseName: loan            databases-gcp    → Cloud SQL の DatabaseInstance、Database、User
  compositionSelector で選ぶ
```

## 1. 3 つの Composition を並べる

`training-pfe-platform-apis` を GitHub で開き、`apis/database/` の 3 つのファイルを見比べてください。

| | `composition-local.yaml` | `composition-aws.yaml` | `composition-gcp.yaml` |
|---|---|---|---|
| ラベル | `provider: local` | `provider: aws` | `provider: gcp` |
| 作るもの | CloudNativePG の `Cluster` | RDS の `Instance` | Cloud SQL の `DatabaseInstance`、`Database`、`User` |
| `size` の意味 | Pod の CPU とメモリ | インスタンスのクラス(`db.t4g.micro` など)、ディスク、マルチ AZ | マシンの種類(`db-custom-1-3840` など)、ディスク、リージョンの冗長化 |
| パスワード | CloudNativePG が作る | RDS の Provider が作り、Secret に書く | Composition が作り、Secret に書く(次から同じ値を使い続ける) |
| ホスト名 | Service の名前(すぐ決まる) | DB ができてから、RDS が決める | DB ができてから、Cloud SQL が決める(プライベート IP) |
| Provider | なし(Crossplane v2 が直接作る) | provider-aws-rds | provider-gcp-sql |

どれも、アプリへの約束は同じです。

- Secret `<名前>-app` に、キー `host`、`port`、`dbname`、`username`、`password` を入れる。
- XR の `status.connection` に、Secret の名前、ホスト名、ポートを書く。

アプリの chart は、この Secret だけを読みます(Ch5-3)。そのため、アプリチームは XR に `compositionSelector` を足すだけで、DB をクラウドに移せます。chart は変えません。

```yaml
apiVersion: platform.example.com/v1alpha1
kind: Database
metadata:
  name: loan-db
spec:
  size: small
  databaseName: loan
  crossplane:
    compositionSelector:
      matchLabels:
        provider: aws
```

## 2. アカウントの値はクラスターの設定から読む

Composition は、パッケージとしてレジストリに公開します。AWS のアカウントのサブネットやセキュリティグループ、Google Cloud のプロジェクトのように、クラスターごとに違う値は Composition に書けません。

そこで、クラスターごとの値を `EnvironmentConfig` `platform-settings` に置き、Composition が読みます(function-go-templating の `ExtraResources`)。`composition-aws.yaml` の最初のほうを見てください。

```yaml
            # プラットフォームの設定(EnvironmentConfig platform-settings)を、Crossplane に読み込ませる
            apiVersion: meta.gotemplating.fn.crossplane.io/v1alpha1
            kind: ExtraResources
            requirements:
              settings:
                apiVersion: apiextensions.crossplane.io/v1beta1
                kind: EnvironmentConfig
                matchName: platform-settings
            {{- /* 1 回目の呼び出しでは、まだ読み込まれていない。読み込まれた後(2 回目)にリソースを作る */}}
            {{- with .extraResources }}
```

`platform-settings` は、`training-pfe-platform-gitops` の `bootstrap/values.yaml` の `platformSettings` から作ります。クラウドで使うクラスターでは、ここに値を書きます。

```yaml
platformSettings:
  aws:
    region: ap-northeast-1
    dbSubnetGroupName: platform-db
    vpcSecurityGroupIds: [sg-0123456789abcdef0]
```

> Ch6 の開発環境(`Environment`)も、同じ `platform-settings` から、イメージのレジストリや Gateway の名前を読みます。

## 3. 手元で確かめる(任意)

クラウドのアカウントが無くても、Composition がどんなリソースを作るかは確かめられます。`training-pfe-platform-apis` の Dev Container で、`make test` を実行します。

```bash
make test
```

`test/cases/database-aws-*` と `database-gcp-*` は、クラウドの Composition のテストです。`make test` は、Composition を展開して期待値と比べるだけでなく、作ったリソースが Provider のスキーマ(RDS の `Instance` に書ける項目など)に合うかも確かめます。初回は、Provider のパッケージをダウンロードするので時間がかかります。

```bash
cat test/cases/database-aws-create/expected.yaml   # XR を作った直後: Secret と RDS の Instance
cat test/cases/database-aws-ready/expected.yaml    # RDS ができた後: Secret に host が入り、XR が Ready
```

## 補足

- **クラウドで使うときの準備**: Provider と認証情報(`providers/aws/`、`providers/gcp/`)、ネットワーク(VPC、DB のサブネット、Cloud SQL のプライベート接続)は、プラットフォームチームが別に用意します。Provider をパッケージの依存(`dependsOn`)に入れていないのは、勉強会の KinD にクラウドの Provider が入らないようにするためです。
- **ほかの API**: `KeyValueStore`(ElastiCache、Memorystore)と `MessageBroker`(Amazon MSK など)も、同じ形でクラウドの Composition を足せます。
