# Ch4-4. リリースと環境の昇格

CI がイメージを push した後に、環境リポジトリへ PR を出すようにします。ブランチとタグで、出す先の環境が決まります。

| きっかけ | イメージ | 環境リポジトリ |
|---|---|---|
| `main` へのマージ | `sha-<短い SHA>` を作って push | dev のタグを書き換える PR を出し、**そのままマージ**する |
| `release/<x.y>` への push | `sha-<短い SHA>` を作って push | staging のタグを書き換える PR を出す。**レビューしてマージ**する |
| タグ `v<x.y.z>` | **作り直さない**。そのコミットのイメージに `<x.y.z>` のタグを追加する | production のタグを書き換える PR を出す。**レビューしてマージ**する |

```
main ──●────────●────────────▶  dev(自動)
        \
         release/1.0 ──●──────▶  staging(PR をマージ)
                       ↑
                     v1.0.0 ──▶  production(PR をマージ)。staging と同じイメージ(digest も同じ)
```

staging で確かめたイメージを、作り直さずに production に出します。タグを追加するだけなので、イメージの digest は変わりません。

この流れは、プラットフォームチームの CI(`training-pfe-platform-pipelines` の reusable workflow と Tekton の Pipeline)に入っています。各サービスのリポジトリでは、`.github/workflows/ci.yaml` に 2 行(`tag-targets` と `promote`)を書くだけです。

## 1. 環境リポジトリのトークンを登録する(最初の 1 回だけ)

### トークンを作る

CI が環境リポジトリに push して PR を作るためのトークンを作ります。GitHub の **Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token** で、次のように設定します。

| 項目 | 値 |
|---|---|
| Resource owner | 環境リポジトリの Owner |
| Repository access | **Only select repositories** で `training-pfe-loan-screening-environments` だけ |

**Repository permissions** では、次の 2 つを追加します。追加した直後は **Read-only** になっているので、**どちらも Read and write に変えてください**。

- Contents: **Read and write**(環境リポジトリへの push に使う)
- Pull requests: **Read and write**(PR の作成とマージに使う)

Metadata の Read-only は自動で付きます。作ったトークン(`github_pat_` で始まる)は、作成した直後の画面でしか表示されません。

作成後、トークンの画面の概要が次のようになっていることを確かめます。

```
Read access to metadata
Read and Write access to code and pull requests
```

「Read access to code」と表示されているときは、Contents が Read-only のままです。

> - 権限を後から変えるときは、**Edit** で変えて保存します。トークンの値は変わらないので、登録し直す必要はありません。**Regenerate token** を押すと値が変わり、登録済みの値は使えなくなります(そのときは、新しい値を登録し直します)。
> - Organization のリポジトリでは、Organization の設定によって、トークンの利用に管理者の承認が必要なことがあります。

### トークンを確かめる

登録する前に、トークンが有効か、push できるかを確かめます。`training-pfe-workshop` の Dev Container で実行します。トークンは入力を求められ、画面や履歴には残りません。

```bash
read -rsp "環境リポジトリのトークン: " T; echo
REPO="$GH_OWNER/training-pfe-loan-screening-environments"
# トークンが有効か(200: 有効、401: 無効)
curl -sS -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $T" "https://api.github.com/repos/$REPO"
# push できるか(200: できる、403: Contents が Read-only、401: 無効)
curl -sS -o /dev/null -w '%{http_code}\n' -u "x-access-token:$T" "https://github.com/$REPO.git/info/refs?service=git-receive-pack"
unset T
```

どちらも `200` なら登録に進みます。`401` のときは、値の誤り(貼り付けのときの欠け、Regenerate する前の古い値)か、有効期限が切れています。作り直すか Regenerate して、新しい値を使います。Pull requests の権限は、このコマンドでは確かめられません。上の概要の表示で確かめてください。

### 登録する

`training-pfe-workshop` の Dev Container で、トークンを登録します。4 つのサービスと chart のリポジトリに、変数 `ENV_REPO`(環境リポジトリ)とシークレット `ENV_REPO_TOKEN` が入ります。

```bash
bash scripts/setup-promote.sh   # トークンの入力を求められる
```

## 2. main → dev(自動)

`training-pfe-loan-status-service` で、何か 1 つ変更して PR を出し、マージします(README に 1 行足すだけでも構いません)。

GitHub Actions の実行を見ます。`test` → `publish` → `promote` と進みます。

```bash
gh run watch --repo "$GH_OWNER/training-pfe-loan-status-service"
```

`promote` が終わると、環境リポジトリに `deploy(dev): status を sha-xxxxxxx にする` という PR ができ、すぐにマージされています。1 分ほどで、Argo CD が dev に反映します。

```bash
gh pr list --repo "$GH_OWNER/training-pfe-loan-screening-environments" --state merged --limit 3
make environments   # dev の loan-status-service だけ、新しいタグになっている
```

## 3. release/1.0 → staging(PR をレビューしてマージ)

リリースブランチを作って push します。`training-pfe-loan-status-service` のクローンで実行します。

```bash
git fetch origin
git switch -c release/1.0 origin/main
git push -u origin release/1.0
```

CI がイメージを push した後、環境リポジトリに `deploy(staging): status を sha-xxxxxxx にする` という PR が出ます。こちらは自動ではマージされません。PR の差分(1 行)と、本文にある元のコミットを確かめてからマージします。

```bash
gh pr list --repo "$GH_OWNER/training-pfe-loan-screening-environments"
gh pr merge <番号> --repo "$GH_OWNER/training-pfe-loan-screening-environments" --squash
make smoke BASE_URL=http://staging.localhost:8080
```

## 4. タグ v1.0.0 → production(PR をレビューしてマージ)

staging で確かめたコミット(`release/1.0` の先頭)にタグを付けます。**`release/1.0` の CI が終わってから**付けてください(タグを追加する元のイメージが、まだ無いことがあるため)。

```bash
git fetch origin
git tag v1.0.0 origin/release/1.0
git push origin v1.0.0
```

CI は、テストの後に `make release-image` を実行します。イメージは作り直さず、`sha-xxxxxxx` のイメージに `1.0.0` のタグを追加します。その後、環境リポジトリに `deploy(production): status を 1.0.0 にする` という PR が出ます。マージすると、production に反映されます。

staging と production で、同じイメージ(digest)が動いていることを確かめます。

```bash
for env in staging production; do
  kubectl -n loan-screening-$env get pod -l app.kubernetes.io/name=loan-status-service \
    -o jsonpath='{.items[0].status.containerStatuses[0].imageID}{"\n"}'
done
```

## 5. 修正を出すとき

修正は、必ず先に `main` に入れます(dev に出ます)。その後、`release/1.0` に cherry-pick する PR を出します(`release/*` も、`main` と同じく PR でしか変えられません)。マージすると staging への PR が出るので、確かめてからタグ `v1.0.1` を付けます。

```bash
git switch -c fix/xxx-1.0 origin/release/1.0
git cherry-pick <main に入れた修正のコミット>
git push -u origin fix/xxx-1.0
gh pr create --base release/1.0 --fill
```

## 6. Tekton で動かすとき

GitHub Actions を使えない環境では、Tekton の Pipeline(Ch3-2)で同じことができます。`training-pfe-platform-pipelines` の Dev Container で、トークンを登録してから、`PROMOTE=true` を付けて動かします。`REVISION` で、出す先の環境が決まります。

```bash
make install                 # Task と Pipeline を入れ直す(promote の Task が増えている)
make env-repo-secret         # 1 で作ったトークンの入力を求められる
make run REPO=loan-status-service REGISTRY=docker.io/<名前空間> PROMOTE=true                        # main → dev
make run REPO=loan-status-service REGISTRY=docker.io/<名前空間> PROMOTE=true REVISION=release/1.0   # → staging
make run REPO=loan-status-service REGISTRY=docker.io/<名前空間> PROMOTE=true REVISION=v1.0.0        # → production
```

## 7. うまくいかないとき

### エラーの確かめ方

promote のジョブが失敗したときは、失敗したステップのログを見ます。GitHub の画面では **Actions** → 失敗した実行 → ジョブ `ci / promote` を開きます。コマンドでは次のように見られます。

```bash
REPO="$GH_OWNER/training-pfe-loan-status-service"     # 失敗したリポジトリ
gh run list --repo "$REPO" --limit 3                  # 失敗した実行の ID を調べる
gh run view <ID> --repo "$REPO" --log-failed          # 失敗したステップのログ
```

| 失敗したステップ | ログのメッセージ | 原因 | 対処 |
|---|---|---|---|
| 環境リポジトリを取得する | `could not read Username for 'https://github.com': terminal prompts disabled` | トークンが無効(401)。値の誤り、Regenerate する前の古い値、有効期限切れ、シークレットの未登録 | 「トークンを確かめる」で `401` なら、作り直すか Regenerate して、`setup-promote.sh` で登録し直す |
| make promote | `Permission to <Owner>/training-pfe-loan-screening-environments.git denied` と `The requested URL returned error: 403` | Contents が Read-only | トークンを **Edit** して Contents を **Read and write** にする(登録し直さなくてよい) |
| make promote | `Resource not accessible by personal access token` | Pull requests の権限が無いか、Read-only | トークンを **Edit** して Pull requests を **Read and write** にする(登録し直さなくてよい) |

`make promote` は、変更を push する前に、書き換えた差分(`dev の portal: sha-xxxxxxx → sha-yyyyyyy`)をログに出します。差分が出た後で失敗しているときは、push か PR の作成の段階(権限)の問題です。push の前に失敗しているので、環境リポジトリにはブランチも PR も残りません。

### 直した後

失敗した実行を、もう一度動かします。シークレットを登録し直したときも、再実行で新しい値が使われます。

```bash
gh run rerun <ID> --repo "$REPO" --failed
```

GitHub の画面では、失敗した実行の **Re-run failed jobs** を押します。

Tekton のときは、`tkn pipelinerun logs --last -n ci` の `promote` のログに、同じメッセージが出ます。トークンは `make env-repo-secret` で登録し直します。

## 補足

- **chart のリリース**: chart のリポジトリ(`training-pfe-helm-loan-screening-application`)も同じ流れです。環境リポジトリの `chartVersion` を書き換える PR が出ます。タグ `v1.0.0` の chart のバージョンは `1.0.0` です。
- **手作業で昇格させるとき**: 環境リポジトリのクローンで `make promote ENVIRONMENT=production COMPONENT=status VERSION=1.0.0` を実行すると、CI と同じ PR を手元から出せます(手元の `gh` の認証を使います)。
- **dev を自動でマージする理由**: `main` は常に動く状態に保つ前提なので、dev には毎回すぐに出します。staging と production は、人が PR を確かめてから出します。
- **トークンの範囲**: CI に渡すトークンは、環境リポジトリだけに絞っています。サービスのリポジトリの CI が、ほかのリポジトリを書き換えることはできません。
