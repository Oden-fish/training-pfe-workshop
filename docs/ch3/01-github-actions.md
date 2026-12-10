# Ch3-1. GitHub Actions の CI

各サービスと Helm chart のリポジトリには、GitHub Actions の CI が入っています。処理の中身は各リポジトリの `Makefile` にあり、共通の流れはプラットフォームチームの reusable workflow(`training-pfe-platform-pipelines`)にまとめています。

| きっかけ | 実行すること |
|---|---|
| PR | テスト(サービスは `make lint test`、chart は `make lint`) |
| `main`、`release/*` への push | テストの後、レジストリに push(サービスは `make image`、chart は `make push`) |
| タグ `v1.2.3` | テストの後、chart はバージョン `1.2.3` を push。サービスはイメージを作り直さず、タグ `1.2.3` を追加する(Ch4-4) |

| push するもの | 名前とタグ |
|---|---|
| サービスのイメージ | `<レジストリ>/<名前空間>/<サービス名>:sha-<短い SHA>` |
| chart(開発版) | `oci://<レジストリ>/<名前空間>/loan-screening-application`、バージョン `0.0.0-sha-<短い SHA>` |

## 1. push 先を登録する(最初の 1 回だけ)

レジストリでアクセストークンを作ります。Docker Hub の場合は、**Account settings → Personal access tokens** で、権限を **Read & Write** にします。

`training-pfe-workshop` の Dev Container で、次のスクリプトを実行します。push 先は `versions.env` の `IMAGE_REGISTRY` と `IMAGE_NAMESPACE` です。

```bash
bash scripts/setup-ci.sh   # トークンの入力を求められる
```

このスクリプトは、各リポジトリに変数(`IMAGE_REGISTRY`、`IMAGE_NAMESPACE`、`REGISTRY_USERNAME`)とシークレット(`REGISTRY_PASSWORD`)を登録します。登録していないリポジトリでは、テストだけが動き、push は行われません。

> Docker Hub では、最初の push のときにリポジトリが自動で作られます。公開範囲はアカウントの既定の設定(**Default privacy**)に従います。KinD から認証なしで pull するので、Public にしてください。

## 2. 動かす

`main` の最新のコミットで動かすには、Actions の画面で最後の実行を開いて **Re-run all jobs** を押すか、PR をマージします。

```bash
gh run list --repo "$GH_OWNER/training-pfe-loan-status-service"
gh run watch --repo "$GH_OWNER/training-pfe-loan-status-service"
```

`publish` のジョブが終わったら、イメージができています。

```bash
docker manifest inspect docker.io/<名前空間>/loan-status-service:sha-<短い SHA>
```

## 3. 新しいイメージをデプロイする

Ch2-4 の `make deploy-app` は、`versions.env` の chart のバージョンが決めたイメージを使います。CI が push したばかりのイメージを試すときは、`training-pfe-workshop` の Dev Container で、そのサービスのタグを指定します。タグは、そのリポジトリの `main` の最新のコミットの SHA(先頭の 7 文字)です。

```bash
make deploy-app HELM_ARGS="--set services.status.tag=sha-xxxxxxx"
make smoke
```

chart の CI が push した新しいバージョンを試すときは、`make deploy-app APP_CHART_VERSION=0.0.0-sha-xxxxxxx` と指定します。動作を確認できたら、chart の既定のタグ(chart のリポジトリの `chart/values.yaml`)と、`versions.env` の `LOAN_SCREENING_CHART_VERSION` を更新します。
