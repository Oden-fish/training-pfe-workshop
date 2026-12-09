# Ch2-4. アプリをデプロイする

与信審査アプリの 4 つのサービスを、Helm chart でクラスターに入れます。アプリはまだ Hello World の段階ですが、サービスとデータサービスのつながりは一通り確認できます。

> CI(Ch3)ができるまでは、手元でビルドしたイメージを使います。CI ができた後は、手順 1 と 2 の代わりに、レジストリのイメージを使います。

## 1. イメージを作る

4 つのサービスのリポジトリを、それぞれ Dev Container で開いて実行します。

```bash
make image IMAGE_TAG=dev
```

対象: `training-pfe-loan-application-service`、`training-pfe-loan-status-service`、`training-pfe-loan-notification-service`、`training-pfe-loan-portal-service`

## 2. イメージをクラスターに入れる

`training-pfe-workshop` の Dev Container で実行します。

```bash
make load-apps
```

1 つのサービスだけを入れ直すときは、`make load-image IMAGE=loan-status-service:dev` を実行し、`kubectl -n loan-screening rollout restart deployment/loan-status-service` で Pod を作り直します(notification は、名前を付け直すために `make load-apps` を使います)。

## 3. インストールする

`training-pfe-helm-loan-screening-application` をクローンし、Dev Container で開いて実行します。

```bash
make deploy-local
```

PostgreSQL と Kafka の起動を待つので、数分かかります。待っている間に Pod が何度か再起動することがありますが、データサービスの準備ができれば起動します。

```bash
kubectl -n loan-screening get pods                     # すべて Running
kubectl -n loan-screening get cluster.postgresql.cnpg.io,kafka,kafkatopic,httproute
```

## 4. 動作を確認する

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

## 5. 片付ける

```bash
make undeploy-local   # アプリとデータだけを消す(chart の Dev Container)
make cluster-down     # クラスターごと消す(workshop の Dev Container)
```
