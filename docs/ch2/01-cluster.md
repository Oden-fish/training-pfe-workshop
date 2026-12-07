# Ch2-1. KinD のクラスターを作る

参加者の RHEL のサーバーに、KinD(Docker のコンテナをノードにする Kubernetes)のクラスターを 1 つ作ります。以降の章も、このクラスターの上で進めます。

## 前提

- [開発環境ガイド](../dev-environment/README.md)の 1章と 2章が終わっている(カーネルパラメーターの設定を含む)。
- このリポジトリをサーバーの `~/work` にクローンし、VS Code の **Reopen in Container** で Dev Container を開いている。`kind`、`kubectl`、`helm` は、この Dev Container に入っています。

```bash
cd ~/work
gh repo clone "$GH_OWNER/training-pfe-workshop"
```

> この Dev Container とアプリの Dev Container は、サーバーの `~/.kube` を共有しています。ここで作ったクラスターは、アプリの Dev Container からも `kubectl` で操作できます。

## 作る

```bash
make help         # ターゲットの一覧
make cluster-up   # クラスター pfe を作る。初回はノードのイメージを取得するので数分かかる
```

確認します。

```bash
kubectl config current-context   # kind-pfe
kubectl get nodes                # pfe-control-plane が Ready
kubectl get pods -A              # すべて Running
```

## 構成

設定は [`cluster/kind.yaml`](../../cluster/kind.yaml) にあります。

- ノードは 1 台です(メモリの節約のため)。
- ノードの 30080 番ポートを、サーバーの `127.0.0.1:8080` で公開しています。次の手順で作る Gateway の入口になります。
- ノードのイメージは、`versions.env` の `KIND_NODE_IMAGE` で固定しています。

`Makefile` の操作は、必ずコンテキスト `kind-pfe` に対して行います。`kubectl` のコンテキストを別のクラスターに切り替えていても、そちらには影響しません。

## 消す

```bash
make cluster-down   # クラスターの中のデータもすべて消える
```

## トラブルシューティング

| 症状 | 原因と対処 |
|---|---|
| `make cluster-up` で `port is already allocated`(8080) | サーバーの 8080 番を使っているプロセスがある。`ss -ltnp \| grep 8080` で確認して止める |
| Pod が `too many open files` で落ちる | inotify の上限が足りない。開発環境ガイドの 2.5 を設定する |
| イメージの取得で `toomanyrequests` | Docker Hub の pull の回数制限。時間をおくか、`docker login` してから `docker pull` し、`make load-image IMAGE=<イメージ>` でクラスターに入れる |
