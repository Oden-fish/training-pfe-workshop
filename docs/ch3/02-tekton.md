# Ch3-2. Tekton の CI

GitHub Actions と同じ CI を、クラスターの中の Tekton で動かします。GitHub Actions を使えない環境でも、この Pipeline だけでテストから push までできます。

```
clone ──▶ test(make lint test)──▶ publish(make image scan sign)
```

どちらも各リポジトリの `Makefile` を呼ぶだけなので、処理の中身は同じです。`make` を実行するコンテナには、そのリポジトリの Dev Container と同じイメージを使います。

## 1. Tekton を入れる

`training-pfe-workshop` の Dev Container で実行します(クラスターは Ch2-1 で作ったもの)。

```bash
make tekton
kubectl get pods -n tekton-pipelines   # すべて Running
```

Pipeline で使うイメージは大きいので、先にクラスターに入れておきます。`make load-image` は、サーバーの Docker に無いイメージを pull してから、クラスターに入れます。

```bash
source versions.env
make load-image IMAGE="docker:$DOCKER_VERSION-dind docker:$DOCKER_VERSION-cli"
make load-image IMAGE="mcr.microsoft.com/devcontainers/java:25 mcr.microsoft.com/devcontainers/go:1.27"
make load-image IMAGE="mcr.microsoft.com/devcontainers/javascript-node:26 mcr.microsoft.com/devcontainers/base:ubuntu-24.04"
```

この手順は省略できますが、その場合は最初の実行でクラスターがイメージを取得するので、時間がかかります。

## 2. Task と Pipeline を入れる

`training-pfe-platform-pipelines` をクローンし、Dev Container で開いて実行します。

```bash
make install
kubectl get task,pipeline -n ci
```

## 3. テストだけを動かす

```bash
make run REPO=loan-status-service
tkn pipelinerun logs --last -f -n ci
```

`REGISTRY` を指定しないと、`publish` は飛ばされます。別のブランチで動かすときは `REVISION=feature/xxx` を付けます。

## 4. レジストリに push する

アクセストークン(Ch3-1 で作ったものでよい)をクラスターに登録します。

```bash
make registry-secret REGISTRY_USERNAME=<ユーザー名>   # トークンの入力を求められる
```

トークンが有効で push できるかは、Ch3-1 の「トークンを確かめる」と同じコマンドで確かめられます。push が `unauthorized` や `denied` で失敗したときも、そこで確かめてから登録し直してください。

push 先を指定して動かします。サービスも chart も、同じ Pipeline です。

```bash
make run REPO=loan-status-service REGISTRY=docker.io/<名前空間>
make run REPO=helm-loan-screening-application REGISTRY=docker.io/<名前空間>
```

`REPO` に指定できるのは、4 つの loan のサービス、`bespoke-dev-portal-service`、`dora-metrics-service`、`helm-loan-screening-application` です。メモリを多く使うので、1 つずつ実行してください。

## 5. 画面で見る

```bash
kubectl port-forward -n tekton-pipelines svc/tekton-dashboard 9097:9097
```

VS Code の **PORTS** ビューで 9097 を転送し、`http://localhost:9097/` を開きます。PipelineRun ごとに、各 Task のログを見られます。

## 補足

- **Docker-in-Docker と特権コンテナ**: Testcontainers のテストと、ポータルのイメージの作成には Docker Engine が必要です。`make` の Task は、特権のサイドカーで Docker Engine を動かしています。特権コンテナはノードの root と同じことができるので、共用のクラスターや本番のクラスターでは使わないでください。
- **片付け**: 終わった PipelineRun は `tkn pipelinerun delete --all -n ci` で消せます。ソースを置いた PVC も一緒に消えます。依存ライブラリのキャッシュ(PVC `ci-cache`)は残ります。
- **自動で起動しない理由**: 参加者のクラスターは外から接続できないので、GitHub の webhook を受け取れません。この教材では、手動で起動します。
