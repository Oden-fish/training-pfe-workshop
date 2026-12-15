# Ch6-2. 開発者ポータルの画面から、開発環境を作る

Ch6-1 では、`kubectl` で `Environment` を作りました。しかし、アプリチームのメンバー全員に「名前空間を作る」「`Environment` を作る」「消した後に名前空間を消す」権限と手順を渡すのは、負担も危険も大きくなります。

そこで、プラットフォームチームが**自作の開発者ポータル**(`training-pfe-bespoke-dev-portal-service`)を用意します。メンバーは、ポータルの画面か簡単な REST API で開発環境を作り、消します。Kubernetes の権限はポータルだけが持ちます。

```
メンバー                    開発者ポータル(名前空間 dev-portal)        Kubernetes
ブラウザ / curl  ─────────▶  POST /api/environments {"name": "dev1"}  ──▶ 名前空間 env-dev1 を作る
                                                                      ──▶ Environment dev1 を作る(Ch6-1)
                            DELETE /api/environments/dev1           ──▶ Environment dev1 を消す
                            (15 秒ごとに片付け)                      ──▶ 中が空になった env-dev1 を消す
```

## 前提

- Ch6-1 の状態。Ch6-1 で作った開発環境は消しておいてください(メモリのため)。

## 1. ポータルを確かめる

ポータルも、`training-pfe-platform-gitops` が入れます(`bootstrap/templates/dev-portal.yaml`。イメージのタグは `bootstrap/values.yaml` の `devPortal.tag`)。

```bash
make dev-portal
```

```
NAME                                 READY   UP-TO-DATE   AVAILABLE   AGE
deployment.apps/bespoke-dev-portal   1/1     1            1           10m
...
画面: http://devportal.localhost:8080/
```

> `deployment.apps/bespoke-dev-portal` が無いときは、`devPortal.tag` が空です。`training-pfe-bespoke-dev-portal-service` の CI が push したイメージのタグ(`sha-<短い SHA>`)を `devPortal.tag` に書く PR を、`training-pfe-platform-gitops` に出してください。

## 2. 画面から作る

ブラウザで `http://devportal.localhost:8080/` を開きます。

1. **名前** に `dev1` と入力します(英小文字、数字、`-` で 20 文字まで)。
2. **アプリとデータサービスを入れる** にチェックが入っていることを確かめ、**作る** をクリックします。
3. 一覧に `dev1` が増え、状態が「準備中」になります。2〜5 分で「使える」になり、アプリの URL と `vcluster connect` のコマンドが表示されます(画面は 5 秒ごとに更新されます)。

URL をクリックすると、Ch6-1 と同じく、自分用の与信審査アプリが開きます。ポータルが作ったのは、Ch6-1 で手で作ったものと同じです。

```bash
kubectl get namespace -l app.kubernetes.io/managed-by=bespoke-dev-portal-service
kubectl get env -A
```

## 3. API から作る

画面が使っている REST API は、スクリプトや CI からも使えます。

```bash
PORTAL=http://devportal.localhost:8080

# 一覧
curl -s $PORTAL/api/environments | jq

# 作る(サービスのイメージのタグも指定できる)
curl -s -X POST $PORTAL/api/environments -H 'Content-Type: application/json' \
  -d '{"name": "dev2", "app": {"enabled": true, "tags": {"status": "dev"}}}' | jq

# 間違った入力は、Kubernetes に届く前に、ポータルが分かりやすいメッセージで断る
curl -s -X POST $PORTAL/api/environments -H 'Content-Type: application/json' \
  -d '{"name": "Dev_2", "app": {"enabled": true}}' | jq
```

```json
{
  "error": "name は英小文字で始め、英小文字、数字、- だけを使ってください(最後は英小文字か数字)"
}
```

## 4. 消す

画面の **消す** をクリックするか、API を呼びます。

```bash
curl -s -X DELETE $PORTAL/api/environments/dev2
```

ポータルは `Environment` だけを消し、すぐに応答します。一覧からはすぐに消えますが、中のリソース(vCluster、アプリ、DB、Kafka)は裏で消えていきます。名前空間 `env-dev2` は、ポータルが 15 秒ごとに確かめて、中が空になってから消します(Ch6-1 の手順 5 を、ポータルが代わりに実行します。1 分ほどかかります)。

```bash
kubectl get namespace -l app.kubernetes.io/managed-by=bespoke-dev-portal-service -w   # env-dev2 が消えるまで待つ(Ctrl+C で終わる)
```

最後に、残っている開発環境もすべて消してください。

## 5. ポータルのしくみを読む

`training-pfe-bespoke-dev-portal-service` を GitHub で開いてください。Go の標準ライブラリと、Kubernetes の client-go だけで書いています。

| ファイル | 内容 |
|---|---|
| `internal/environments/kubernetes.go` | 名前空間と `Environment` を作る、一覧する、消す。消した後に名前空間を片付ける |
| `internal/environments/environments.go` | 入力のチェック(名前、サービスの名前、タグ) |
| `internal/server/server.go` | REST API |
| `internal/server/web/` | 画面(HTML、CSS、JavaScript。実行ファイルに埋め込む) |

ポータルに渡している権限は、`training-pfe-platform-gitops` の `bootstrap/templates/dev-portal.yaml` の `ClusterRole` です。名前空間と `Environment` の作成と削除のほかは、片付けの判断に使う一覧だけです。また、ポータルは自分が作った名前空間(ラベル `app.kubernetes.io/managed-by=bespoke-dev-portal-service`)しか消しません。

## 補足

- **ポータルを変更して試す**: `training-pfe-bespoke-dev-portal-service` の Dev Container で `make run` を実行すると、kubeconfig のクラスターを使って、手元でポータルが動きます(`http://localhost:8084/`)。クラスターの中のポータルを差し替えるときは、`make image IMAGE_TAG=dev` の後に、`training-pfe-workshop` で `make load-dev-images SERVICES=bespoke-dev-portal-service` を実行し、`devPortal.tag` を `dev` にします。
- **薄いポータルにする理由**: ポータルは、プラットフォームの API(`Environment`)を呼ぶだけにしています。開発環境の作り方(vCluster の設定、データサービス、アプリの入れ方)を変えるときは Composition だけを変えればよく、ポータルは変えずに済みます。ポータルを自作すると画面も API も自由に作れる一方で、作って保守する手間がかかります。
