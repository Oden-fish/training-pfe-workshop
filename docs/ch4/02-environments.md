# Ch4-2. 環境を Git から作る

dev / staging / production の 3 つの環境を、環境リポジトリの内容から Argo CD に作らせます。

## 1. 2 つのリポジトリを読む

| リポジトリ | 持ち主 | 内容 |
|---|---|---|
| `training-pfe-platform-gitops` | プラットフォームチーム | Argo CD の起点(`bootstrap/`)。アプリチームがデプロイしてよい範囲(AppProject)と、環境リポジトリを読む ApplicationSet |
| `training-pfe-loan-screening-environments` | アプリチーム | 環境ごとの chart のバージョン(`envs/<環境>/environment.yaml`)と values(`envs/<環境>/values.yaml`) |

GitHub で、環境リポジトリの `envs/staging/` を開いてみてください。chart のバージョンと、4 つのサービスのイメージのタグが書いてあります。このリポジトリを見れば、どの環境に何が出ているかが分かります。

```yaml
# envs/staging/environment.yaml
chartVersion: 0.0.0-sha-0041aea
```

```yaml
# envs/staging/values.yaml(一部)
gateway:
  hostnames:
    - staging.localhost
services:
  application:
    tag: sha-1c04340
  status:
    tag: sha-0aca396
```

イメージと chart の取得元(レジストリ)は、環境リポジトリには書きません。プラットフォームの設定(`versions.env` の `IMAGE_REGISTRY` と `IMAGE_NAMESPACE`)で決まります。

## 2. root の Application を作る

`training-pfe-workshop` の Dev Container で実行します。

```bash
make gitops
```

Argo CD に、root の Application `platform` を 1 つだけ作ります。ここから先は、すべて Git の内容から作られます。

```
Application platform(make gitops で作る)
  └─ training-pfe-platform-gitops の bootstrap/
       ├─ AppProject loan-screening
       └─ ApplicationSet loan-screening
            └─ 環境リポジトリの envs/*/environment.yaml ごとに
                 ├─ Application loan-screening-dev
                 ├─ Application loan-screening-staging
                 └─ Application loan-screening-production
```

`make gitops` は、Git のリポジトリの URL とレジストリを、root の Application の値として渡します。

| 値 | 既定値 | 変えるとき |
|---|---|---|
| `GIT_BASE` | このリポジトリ(`training-pfe-workshop`)の clone 元の Owner(`https://github.com/<Owner>`) | 2 つのリポジトリが別の Owner にあるとき |
| `GITOPS_REPO_URL` | `<GIT_BASE>/training-pfe-platform-gitops` | |
| `ENVIRONMENTS_REPO_URL` | `<GIT_BASE>/training-pfe-loan-screening-environments` | 自分用の環境リポジトリを使うとき |
| `APP_REGISTRY` | `<IMAGE_REGISTRY>/<IMAGE_NAMESPACE>`(`versions.env`) | |

例: `make gitops ENVIRONMENTS_REPO_URL=https://github.com/<自分の Owner>/training-pfe-loan-screening-environments`

> **private のリポジトリのとき**: Argo CD がリポジトリを読むための認証情報が必要です。読み取りだけの fine-grained personal access token(対象は 2 つのリポジトリ、権限は **Contents** の Read-only)を作り、`make argocd-repo-creds` で登録してから `make gitops` を実行してください。public のリポジトリでは不要です。

## 3. 3 つの環境ができるのを待つ

```bash
make wait-environments   # 3 つの Application が Healthy になるまで待つ(初回は 5〜10 分)
make environments        # Argo CD の状態と、各環境で動いているイメージ
```

Argo CD の画面(`http://argocd.localhost:8080/`)でも見てみましょう。`loan-screening-staging` を開くと、chart から作られたリソース(Deployment、Kafka、PostgreSQL の Cluster、HTTPRoute など)が木の形で表示されます。**APP DETAILS** の **SOURCES** には、chart(OCI レジストリ)と環境リポジトリの 2 つが表示されます。

## 4. 動作を確かめる

環境ごとに URL が違います。

```bash
make smoke BASE_URL=http://dev.localhost:8080
make smoke BASE_URL=http://staging.localhost:8080
make smoke BASE_URL=http://production.localhost:8080
```

PC のブラウザでも、`http://staging.localhost:8080/` と `http://staging.localhost:8080/mailpit/` を開けます。3 つの環境は名前空間で分かれていて、データサービス(PostgreSQL、Kafka、Valkey)も環境ごとに別です。staging から送ったイベントは、production には届きません。

## 補足

- **環境を増やすとき**: 環境リポジトリに `envs/<環境>/` を追加する PR を出します。マージすると、ApplicationSet が Application `loan-screening-<環境>` を作ります。AppProject が許しているのは `loan-screening-*` の名前空間だけなので、アプリチームはそれ以外の場所にはデプロイできません。
- **片付け**: `kubectl -n argocd delete application platform` で root の Application を消しても、ApplicationSet と環境は残ります。環境ごと消すときは、続けて `kubectl -n argocd delete applicationset loan-screening` を実行します(Application とその中のリソースが消えます)。クラスターごと消すときは `make cluster-down` です。
