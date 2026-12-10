# Ch2-4. アプリをデプロイする

与信審査アプリの 4 つのサービスを、Helm chart でクラスターに入れます。アプリはまだ Hello World の段階ですが、サービスとデータサービスのつながりは一通り確認できます。

chart とサービスのイメージは、CI(Ch3)がレジストリに push したものを使います。手元でビルドする必要はありません。

| 使うもの | 取得元 |
|---|---|
| chart | `oci://<IMAGE_REGISTRY>/<IMAGE_NAMESPACE>/loan-screening-application`、バージョンは `versions.env` の `LOAN_SCREENING_CHART_VERSION` |
| サービスのイメージ | `<IMAGE_REGISTRY>/<IMAGE_NAMESPACE>/<サービス名>:sha-<短い SHA>`。タグは chart の既定値で決まっている |

chart のバージョンを決めれば、4 つのサービスのイメージも決まります。chart の既定のタグは、4 つを組み合わせて動作を確認したものです。

> レジストリは認証なしで pull します。Docker Hub では、ログインしていない pull に回数の上限(送信元の IP アドレスごと)があります。上限に達して `ImagePullBackOff` になったときは、講師に相談してください。

## 1. インストールする

`training-pfe-workshop` の Dev Container で実行します。

```bash
make deploy-app
```

名前空間 `loan-screening` を作ってサービスメッシュ(Istio の ambient)に入れ、chart をインストールして、すべての Pod が動くまで待ちます。イメージの取得と、PostgreSQL や Kafka の起動を待つので、5 分ほどかかります。待っている間に Pod が何度か再起動することがありますが、データサービスの準備ができれば起動します。

```bash
helm list -n loan-screening                            # CHART が loan-screening-application-<バージョン>
kubectl -n loan-screening get pods                     # すべて Running
kubectl -n loan-screening get deploy -o wide           # IMAGES がレジストリのイメージ
kubectl -n loan-screening get cluster.postgresql.cnpg.io,kafka,kafkatopic,httproute
```

## 2. 動作を確認する

コマンドで通しの確認をします。

```bash
make smoke
# OK: ポータルから 3 つのバックエンドに接続できる
# OK: イベントを送った(smoke-...)
# OK: loan-status-service がイベントを受け取った(Kafka → Valkey)
# OK: loan-notification-service がメールを送った(Kafka → Mailpit)
```

PC のブラウザでも確認します。VS Code の **PORTS** ビューに 8080 があることを確かめてから(無ければ **Forward a Port** で追加)、次を開きます。

1. `http://localhost:8080/`: 3 つのバックエンドの応答が表示されます。メッセージを入力して「送信」を押し、少し待ってからページを開き直すと、「最後に受け取ったイベント」が変わります。
2. `http://localhost:8080/mailpit/`: 同じメッセージが、メールで届いています。

データサービスの中身も見られます。

```bash
kubectl -n loan-screening exec loan-postgresql-1 -c postgres -- psql -d loan -c 'SELECT * FROM greeting'
kubectl -n loan-screening exec deploy/loan-valkey -- valkey-cli GET hello:last-event
kubectl -n loan-screening exec loan-kafka-dual-role-0 -- bin/kafka-console-consumer.sh \
  --bootstrap-server localhost:9092 --topic loan-application-events --from-beginning \
  --formatter-property print.headers=true --timeout-ms 5000   # 5 秒後に TimeoutException と表示されて終わる
```

アプリ間の通信が、サービスメッシュ(ambient)で暗号化されていることも確認できます。ztunnel のログに、接続元と接続先の ID(`spiffe://...`)が出ます。

```bash
kubectl -n istio-system logs ds/ztunnel --tail=200 | grep 'dst.hbone_addr' | grep 'loan-kafka' | tail -3
```

## 3. 自分のサービスだけを差し替える(任意)

サービスを変更したときは、そのサービスのイメージだけを手元で作ってクラスターに入れ、ほかのサービスはレジストリのイメージのまま確認できます。ここでは `loan-status-service` を例にします。

1. `training-pfe-loan-status-service` の Dev Container で、イメージを作ります。

   ```bash
   make image IMAGE_TAG=dev
   ```

2. `training-pfe-workshop` の Dev Container で、イメージをクラスターに入れ、そのサービスのタグだけを `dev` にします。

   ```bash
   make load-dev-images SERVICES=loan-status-service
   make deploy-app HELM_ARGS="--set services.status.tag=dev"
   ```

   `load-dev-images` は、手元のイメージ(`loan-status-service:dev`)に、レジストリのイメージと同じ名前(`<IMAGE_REGISTRY>/<IMAGE_NAMESPACE>/loan-status-service:dev`)を付けてから入れます。chart の取得元を変えずに、タグだけで差し替えられます。`HELM_ARGS` で指定する名前は、`application`、`status`、`notification`、`portal` です。

3. 同じタグ(`dev`)のイメージを作り直したときは、もう一度クラスターに入れ、Pod を作り直します。

   ```bash
   make load-dev-images SERVICES=loan-status-service
   kubectl -n loan-screening rollout restart deployment/loan-status-service
   ```

レジストリのイメージに戻すときは、`HELM_ARGS` を付けずに `make deploy-app` を実行します。

## 4. 片付ける

```bash
make undeploy-app     # アプリとデータだけを消す
make cluster-down     # クラスターごと消す
```

## 補足

- **chart を変更するとき**は、`training-pfe-helm-loan-screening-application` の Dev Container で、手元の chart をインストールして確認します(`make deploy-local REGISTRY=<IMAGE_REGISTRY>/<IMAGE_NAMESPACE>`)。詳しくは、そのリポジトリの README を参照してください。
- **chart のバージョンを上げるとき**は、chart のリポジトリの CI が push した新しいバージョン(`0.0.0-sha-<短い SHA>`)で動作を確認し、`versions.env` の `LOAN_SCREENING_CHART_VERSION` を書き換えます。一時的に別のバージョンを試すときは、`make deploy-app APP_CHART_VERSION=<バージョン>` と指定します。
