# Ch4-1. Argo CD を入れる

Ch4 では、アプリのデプロイを GitOps に切り替えます。どの環境に何を出すかを Git のリポジトリに書き、Argo CD がその内容をクラスターに反映します。Ch2-4 の `make deploy-app` のように、人がクラスターに直接インストールすることはしなくなります。

```
training-pfe-platform-gitops          プラットフォームチームが管理する。Argo CD の起点
  └─ ApplicationSet loan-screening
       │ 読む
       ▼
training-pfe-loan-screening-environments   アプリチームが管理する。環境ごとの chart のバージョンとタグ
  envs/dev/        ─▶ 名前空間 loan-screening-dev         http://dev.localhost:8080/
  envs/staging/    ─▶ 名前空間 loan-screening-staging     http://staging.localhost:8080/
  envs/production/ ─▶ 名前空間 loan-screening-production  http://production.localhost:8080/
```

| 節 | 内容 |
|---|---|
| Ch4-1(この節) | Argo CD を入れて、画面を開く |
| [Ch4-2](02-environments.md) | 3 つの環境を、環境リポジトリから作る |
| [Ch4-3](03-change-by-pr.md) | 環境を PR で変える。クラスターを直接変えても戻ることを確かめる |
| [Ch4-4](04-release-flow.md) | CI が環境リポジトリに PR を出す。`main` → dev、`release/*` → staging、タグ → production |

## 前提

- Ch2-1〜Ch2-3 で作ったクラスター(`make platform`)。
- メモリ: 3 つの環境で、アプリとデータサービスが合わせて約 7.5 GB を要求します。Argo CD やプラットフォームの部品を含めると約 10 GB です。サーバーのメモリが 16 GB のときは、Tekton(Ch3-2)の PipelineRun を同時に 1 つだけにしてください。

## 1. Ch2 のアプリを片付ける

Ch2-4 で入れたアプリ(名前空間 `loan-screening`)は、Ch4 では使いません。メモリを空けるために消します。`training-pfe-workshop` の Dev Container で実行します。

```bash
make undeploy-app
```

## 2. Argo CD を入れる

```bash
make argocd
kubectl get pods -n argocd   # すべて Running
```

`make argocd` は、次のことを行います。

1. Argo CD の公式のマニフェスト(`versions.env` の `ARGOCD_VERSION`)を入れる。
2. 設定を入れる(`cluster/argocd/config.yaml`)。勉強会の Gateway は HTTP だけなので、`argocd-server` を HTTP で待ち受けさせます。また、クラスターは外から接続できず GitHub の webhook を受け取れないので、Git の変更を確かめる間隔を 60 秒に縮めます。
3. 画面を共有の Gateway で公開する(`cluster/argocd/httproute.yaml`、ホスト名 `argocd.localhost`)。

## 3. 画面を開く

ログインのパスワードを表示します。ユーザー名は `admin` です。

```bash
make argocd-password
```

VS Code の **PORTS** ビューに 8080 があることを確かめてから、PC のブラウザで `http://argocd.localhost:8080/` を開いてログインします。まだ Application はありません。

> `*.localhost` は、ブラウザ(Chrome、Edge、Firefox)と curl が 127.0.0.1 として扱います。hosts ファイルを書き換える必要はありません。Gateway は、ホスト名(`argocd.localhost`、`dev.localhost` など)で振り分けます。

## 補足

- **Argo CD の入れ方**: 公式のマニフェストをそのまま入れ、設定だけを別に apply しています。設定は別の field manager で入れるので、`make argocd` をもう一度実行しても(Argo CD を上げるときも)、設定は消えません。
- **Argo CD 自身の管理**: Argo CD 本体と、Istio、CloudNativePG、Strimzi などの部品は、Ch2 と同じく `make` で入れています。Argo CD に任せるのは、アプリの環境だけです。
