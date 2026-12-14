# Ch5-3. 環境のデータサービスを API に切り替える

Ch4 の環境では、アプリの chart がデータサービスも作っています。これを、環境リポジトリに書いた XR(プラットフォームの API)で作る形に切り替えます。

| | Ch4 | Ch5-3 の後 |
|---|---|---|
| データサービスを作るもの | アプリの chart(`postgresql.enabled: true` など) | 環境リポジトリの `envs/<環境>/infrastructure.yaml` に書いた XR |
| アプリチームが知っている必要があること | CloudNativePG と Strimzi の書き方 | プラットフォームの API(大きさ、DB の名前、トピック) |
| アプリの接続先 | chart の中で決まる | XR が返す接続情報(`status.connection`)を values に書く |

chart のバージョンは変えません。chart は Ch2 のときから、データサービスを外に出せるように作ってあります(`postgresql.enabled: false` など)。

環境は 1 つずつ切り替えます(切り替えの間は、データサービスが一時的に 2 組になるため)。

## 1. dev を切り替える

Ch4-3 でクローンした環境リポジトリで作業します。

```bash
cd ~/work/training-pfe-loan-screening-environments
git switch main && git pull
git switch -c feature/dev-data-services
```

### データサービスを宣言する

`envs/dev/infrastructure.yaml` を作ります。ApplicationSet が、このファイルがある環境では XR も入れます(Ch5-1 で `platform-gitops` に追加したもの)。

```bash
cat > envs/dev/infrastructure.yaml <<'EOF'
# この環境のデータサービス。プラットフォームの API(training-pfe-platform-apis)で作る。
# sync-wave: Argo CD は、これらの準備ができてからアプリ(chart)を入れる
apiVersion: platform.example.com/v1alpha1
kind: Database
metadata:
  name: loan-db
  annotations:
    argocd.argoproj.io/sync-wave: "-1"
spec:
  size: small
  databaseName: loan
---
apiVersion: platform.example.com/v1alpha1
kind: KeyValueStore
metadata:
  name: loan-cache
  annotations:
    argocd.argoproj.io/sync-wave: "-1"
spec:
  size: small
---
apiVersion: platform.example.com/v1alpha1
kind: MessageBroker
metadata:
  name: loan-broker
  annotations:
    argocd.argoproj.io/sync-wave: "-1"
spec:
  size: small
  topics:
    - name: loan-application-events
EOF
```

### アプリの接続先を変える

`envs/dev/values.yaml` の最後に、次を足します。chart にデータサービスを作らせず、XR が作ったものに接続させます。

```bash
cat >> envs/dev/values.yaml <<'EOF'
# データサービスは chart で作らず、infrastructure.yaml の XR が作ったものに接続する(値は XR の status.connection)
postgresql:
  enabled: false
  existingSecret: loan-db-app
kafka:
  enabled: false
  bootstrapServers: loan-broker-kafka-bootstrap:9092
valkey:
  enabled: false
  url: redis://loan-cache:6379
EOF
```

接続先の名前は、XR の名前から決まります(`training-pfe-platform-apis` の README を参照)。XR を作った後は、`kubectl get db,kvs,mb` の表示や `status.connection` でも確かめられます。

> `values.yaml` には空行を入れないでください。CI の `make promote` が yq で書き換えると、空行が消えて差分が読みにくくなるためです(Ch4-4)。

### PR を出してマージする

```bash
git add envs/dev
git commit -m "feat: dev のデータサービスをプラットフォームの API で作る"
git push -u origin feature/dev-data-services
gh pr create --fill
gh pr merge --squash --delete-branch
```

### 切り替わるのを見る

Argo CD の画面で `loan-screening-dev` を開くと、次の順に進みます(1 分ほどで Argo CD が変更に気づきます)。

1. XR(`Database`、`KeyValueStore`、`MessageBroker`)ができる。準備ができるまで **Progressing**(2〜3 分)。XR の下に、Crossplane が作った `Cluster` や `Kafka` が表示される。
2. XR がすべて **Healthy** になると、アプリの Deployment が新しい接続先で入れ直される。
3. chart が作っていた古いデータサービス(`loan-postgresql`、`loan-kafka`、`loan-valkey`)が消される。

```bash
kubectl get db,kvs,mb -n loan-screening-dev -w   # READY が True になるまで(Ctrl+C で終わる)
make wait-environments
kubectl get cluster.postgresql.cnpg.io,kafka -n loan-screening-dev   # loan-db と loan-broker だけになる
make smoke BASE_URL=http://dev.localhost:8080
```

> **データは引き継がれません。** 新しい DB と Kafka は空の状態から始まります。実際の環境で切り替えるときは、データの移行を計画する必要があります。

## 2. staging と production を切り替える

dev と同じ変更を、1 環境ずつ PR にします。dev の `smoke` が通ってから staging、staging が終わってから production、の順にします。

```bash
git switch main && git pull
git switch -c feature/staging-data-services
cp envs/dev/infrastructure.yaml envs/staging/
sed -n '/^# データサービスは chart で作らず/,$p' envs/dev/values.yaml >> envs/staging/values.yaml
git diff   # staging の values.yaml の最後に、dev と同じ内容が足されたことを確かめる
git add envs/staging
git commit -m "feat: staging のデータサービスをプラットフォームの API で作る"
git push -u origin feature/staging-data-services
gh pr create --fill
gh pr merge --squash --delete-branch
```

マージした後に `make wait-environments` と `make smoke BASE_URL=http://staging.localhost:8080` で確かめてから、production も同じように切り替えます。

## 補足

- **sync wave**: `argocd.argoproj.io/sync-wave` が小さいものから順に入れ、それぞれの準備ができる(Healthy になる)まで次に進みません。XR の準備ができたかは、Ch5-1 の `make argocd` で入れた設定で判断しています。
- **元に戻すとき**: PR を revert します。chart がまたデータサービスを作り、XR は消されます(XR が作った DB や Kafka も消えます)。
- **環境ごとに大きさを変える**: たとえば production だけ `size: medium` にできます。クラスターのメモリに余裕があるときに試してください(medium の DB は 2 台で、複製を持ちます)。
- **アプリチームに書かせないもの**: いまの AppProject では、アプリチームは環境リポジトリに CloudNativePG の `Cluster` を直接書くこともできます。プラットフォームの API だけを使わせたいときは、AppProject で書けるリソースの種類を絞るか(`namespaceResourceWhitelist`)、ポリシー(Kyverno の章)で制限します。
