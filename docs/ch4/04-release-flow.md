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

CI が環境リポジトリに push して PR を作るためのトークンを作ります。GitHub の **Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token** で、次のように設定します。

| 項目 | 値 |
|---|---|
| Resource owner | 環境リポジトリの Owner |
| Repository access | **Only select repositories** で `training-pfe-loan-screening-environments` だけ |
| Permissions | **Contents** と **Pull requests** を Read and write |

> Organization のリポジトリでは、Organization の設定によって、トークンの利用に管理者の承認が必要なことがあります。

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

## 補足

- **chart のリリース**: chart のリポジトリ(`training-pfe-helm-loan-screening-application`)も同じ流れです。環境リポジトリの `chartVersion` を書き換える PR が出ます。タグ `v1.0.0` の chart のバージョンは `1.0.0` です。
- **手作業で昇格させるとき**: 環境リポジトリのクローンで `make promote ENVIRONMENT=production COMPONENT=status VERSION=1.0.0` を実行すると、CI と同じ PR を手元から出せます(手元の `gh` の認証を使います)。
- **dev を自動でマージする理由**: `main` は常に動く状態に保つ前提なので、dev には毎回すぐに出します。staging と production は、人が PR を確かめてから出します。
- **トークンの範囲**: CI に渡すトークンは、環境リポジトリだけに絞っています。サービスのリポジトリの CI が、ほかのリポジトリを書き換えることはできません。
