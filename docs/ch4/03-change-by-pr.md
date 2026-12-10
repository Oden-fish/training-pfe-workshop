# Ch4-3. 環境を PR で変える

環境の変更は、環境リポジトリへの PR で行います。マージすると、Argo CD がクラスターに反映します。クラスターを直接変えても、Argo CD が Git の内容に戻します。

## 1. 環境リポジトリをクローンする

サーバーの `~/work` で実行します(Dev Container の中でも構いません)。

```bash
cd ~/work
gh repo clone "$GH_OWNER/training-pfe-loan-screening-environments"
cd training-pfe-loan-screening-environments
make show   # 環境ごとの chart のバージョンとタグ
```

## 2. staging の Pod を 2 つにする

ブランチを作り、`envs/staging/values.yaml` の `services.status` に `replicas: 2` を足します。

```yaml
services:
  # (略)
  status:
    tag: sha-0aca396
    replicas: 2
```

PR を出して、マージします。

```bash
git switch -c feature/staging-status-replicas
git commit -am "feat: staging の loan-status-service を 2 つにする"
git push -u origin feature/staging-status-replicas
gh pr create --fill
gh pr merge --squash --delete-branch
```

1 分ほど待つと、Argo CD が変更に気づいて反映します。待たずに反映させるときは、Argo CD の画面で `loan-screening-staging` を開き、**REFRESH** を押します。

```bash
kubectl -n loan-screening-staging get deploy loan-status-service   # READY が 2/2
kubectl -n loan-screening-dev get deploy loan-status-service       # ほかの環境は 1/1 のまま
```

Argo CD の画面の **HISTORY AND ROLLBACK** には、同期した環境リポジトリのコミットが並びます。誰がいつ何を変えたかは、環境リポジトリの履歴(PR)で追えます。

## 3. クラスターを直接変えてみる

Argo CD の Application は、自動で同期する設定(`selfHeal`)になっています。Git の内容と違うものは、すぐに戻されます。

```bash
kubectl -n loan-screening-staging scale deploy loan-status-service --replicas=1
kubectl -n loan-screening-staging get deploy loan-status-service -w   # 数秒で 2 に戻る(Ctrl+C で終わる)
kubectl -n loan-screening-staging delete deploy loan-portal-service   # 消しても作り直される
```

## 4. 変更を元に戻す

GitOps では、元に戻すことも Git の変更(revert)で行います。GitHub の PR の画面で **Revert** を押すと、元に戻す PR が作られます。マージすると、staging の Pod は 1 つに戻ります。

```bash
gh pr list --state merged --limit 3   # さっきの PR の番号を調べる
```

> Argo CD の画面にも **ROLLBACK** のボタンがありますが、自動で同期する Application では使えません。クラスターだけを戻しても、Git の内容とずれてしまうためです。

## 補足

- **何を環境リポジトリに書くか**: 環境ごとに変える値(イメージのタグ、レプリカの数、ホスト名など)だけを書き、残りは chart の既定値に任せます。chart の `values.yaml` にある値は、どれも上書きできます。
- **同期の間隔**: Argo CD は 60 秒ごとに Git を確かめます(`make argocd` で設定)。GitHub の webhook を受け取れる環境では、webhook で即座に反映させるのが普通です。
