# Ch3-1. GitHub Actions の CI

各サービスと Helm chart のリポジトリには、GitHub Actions の CI が入っています。処理の中身は各リポジトリの `Makefile` にあり、共通の流れはプラットフォームチームの reusable workflow(`training-pfe-platform-pipelines`)にまとめています。

| きっかけ | 実行すること |
|---|---|
| PR | テスト(サービスは `make lint test`、chart は `make lint`) |
| `main`、`release/*` への push | テストの後、レジストリに push(サービスは `make image scan sign`、chart は `make push`) |
| タグ `v1.2.3` | テストの後、chart はバージョン `1.2.3` を push。サービスはイメージを作り直さず、タグ `1.2.3` を追加する(Ch4-4) |

| push するもの | 名前とタグ |
|---|---|
| サービスのイメージ | `<レジストリ>/<名前空間>/<サービス名>:sha-<短い SHA>` |
| chart(開発版) | `oci://<レジストリ>/<名前空間>/loan-screening-application`、バージョン `0.0.0-sha-<短い SHA>` |

## 1. push 先を登録する(最初の 1 回だけ)

### トークンを作る

レジストリでアクセストークンを作ります。Docker Hub の場合は、**Account settings → Personal access tokens → Generate new token** で、次のように設定します。

- Access permissions: **Read & Write**(既定の **Read-only** のままでは push できません)

作ったトークン(`dckr_pat_` で始まる)は、作成した直後の画面でしか表示されません。

### トークンを確かめる

登録する前に、トークンが有効か、push できるかを確かめます。`training-pfe-workshop` の Dev Container で実行します。トークンは入力を求められ、画面や履歴には残りません。

```bash
source versions.env
U="$IMAGE_NAMESPACE"   # Docker Hub のユーザー名。名前空間と違うときは書き換える
read -rsp "Docker Hub のトークン: " T; echo
curl -sS -u "$U:$T" \
  "https://auth.docker.io/token?service=registry.docker.io&scope=repository:$IMAGE_NAMESPACE/loan-status-service:pull,push" \
  | jq -c 'if .token then .token | split(".")[1] | gsub("-"; "+") | gsub("_"; "/") | (. + "===") | .[0:(length - length % 4)]
           | @base64d | fromjson | .access[0].actions else . end'
unset T
```

Docker Hub が返すトークンには、許された操作(`pull`、`push`)が入っています。それを表示します。

| 表示 | 意味 |
|---|---|
| `["pull","push"]` | 有効で、push できる。登録に進む |
| `["pull"]` | トークンは有効だが push できない。権限が Read-only か、ユーザー名と名前空間の組み合わせが違う |
| `{"details":"incorrect username or password"}` | ユーザー名かトークンが違う。値の誤りか、トークンが削除・失効している |

### 登録する

`training-pfe-workshop` の Dev Container で、次のスクリプトを実行します。push 先は `versions.env` の `IMAGE_REGISTRY` と `IMAGE_NAMESPACE` です。

```bash
bash scripts/setup-ci.sh   # トークンの入力を求められる
```

このスクリプトは、各リポジトリに変数(`IMAGE_REGISTRY`、`IMAGE_NAMESPACE`、`REGISTRY_USERNAME`)とシークレット(`REGISTRY_PASSWORD`)を登録します。登録していないリポジトリでは、テストだけが動き、push は行われません。

> Docker Hub では、最初の push のときにリポジトリが自動で作られます。公開範囲はアカウントの既定の設定(**Default privacy**)に従います。KinD から認証なしで pull するので、Public にしてください。

うまくいかないときは、失敗した実行のログ(`gh run view <ID> --repo <リポジトリ> --log-failed`)を見ます。ステップ「レジストリにログインする」で `unauthorized: incorrect username or password` と出るときは、トークンかユーザー名が違います。publish のステップの push で `denied` や `unauthorized` と出るときは、トークンの権限が Read-only か、名前空間が違います。どちらも、上の「トークンを確かめる」で確かめてから、`setup-ci.sh` で登録し直し、失敗した実行を **Re-run failed jobs** で動かし直します。

## 2. 動かす

`main` の最新のコミットで動かすには、Actions の画面で最後の実行を開いて **Re-run all jobs** を押すか、PR をマージします。

```bash
gh run list --repo "$GH_OWNER/training-pfe-loan-status-service"
gh run watch --repo "$GH_OWNER/training-pfe-loan-status-service"
```

> サービスの `publish` では、push(`make image`)に続けて、脆弱性の検査(`make scan`)と署名(`make sign`)も動きます。署名の鍵はまだ登録していないので、`署名しません` という警告が出ますが、そのままで構いません。[追加3](../extra/03-supply-chain.md) で使います。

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
