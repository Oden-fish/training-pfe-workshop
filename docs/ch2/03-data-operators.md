# Ch2-3. データサービスのオペレーターを入れる

アプリが使う PostgreSQL と Kafka は、**オペレーター**(カスタムリソースを見て、データベースやブローカーの Pod を作り、管理するプログラム)に任せます。ここではオペレーターだけを入れます。データベースや Kafka の本体は、次の手順でアプリと一緒に作ります。

```bash
make data-operators
```

| オペレーター | 名前空間 | アプリ側が作るリソース |
|---|---|---|
| CloudNativePG(CNPG) | `cnpg-system` | `Cluster`(PostgreSQL) |
| Strimzi | `strimzi-system` | `Kafka`、`KafkaNodePool`、`KafkaTopic` |

Valkey は、キャッシュとして 1 台を使うだけなので、オペレーターを使わずに普通の Deployment で動かします。

確認します。

```bash
kubectl get pods -n cnpg-system      # cnpg-controller-manager が Running
kubectl get pods -n strimzi-system   # strimzi-cluster-operator が Running
kubectl api-resources --api-group=postgresql.cnpg.io
kubectl api-resources --api-group=kafka.strimzi.io
```

## まとめて実行する

クラスターを作り直すときは、Ch2-1 から Ch2-3 までを 1 つのコマンドで実行できます。

```bash
make platform
```

これらの部品は、Ch4 で Argo CD を入れた後も `make` で管理します。Ch4 で Argo CD に任せるのは、アプリの環境(dev / staging / production)だけです。
