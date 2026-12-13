# Ch5-2. API を使って DB と Kafka を作ってみる

アプリチームの立場で、プラットフォームの API を使ってみます。練習用の名前空間 `team-a` を使い、最後に消します。

## 1. DB を作る

```bash
kubectl create namespace team-a
kubectl apply -n team-a -f - <<'EOF'
apiVersion: platform.example.com/v1alpha1
kind: Database
metadata:
  name: example-db
spec:
  size: small
  databaseName: loan
EOF
```

アプリチームが書いたのは、大きさと DB の名前だけです。CloudNativePG のことは何も書いていません。

```bash
kubectl get db -n team-a -w   # READY が True になるまで待つ(1〜2 分。Ctrl+C で終わる)
```

```
NAME         SIZE    SECRET           SYNCED   READY   RESPONSIVE   COMPOSITION       AGE
example-db   small   example-db-app   True     True    True         databases-local   75s
```

`COMPOSITION` は、Crossplane が選んだ作り方です。`SECRET` は、接続情報が入った Secret の名前です(XRD の `status.connection` に、Composition が書いたもの)。

## 2. 何が作られたかを見る

```bash
crossplane resource trace database example-db -n team-a
```

```
NAME                                SYNCED   READY   STATUS
Database/example-db (team-a)        True     True    Available
└─ Cluster/example-db (team-a)      -        True
```

`Database` から、CloudNativePG の `Cluster` が作られています。その先は、Ch2 と同じく CloudNativePG が PostgreSQL の Pod を作ります。

```bash
kubectl get cluster.postgresql.cnpg.io,pods -n team-a
kubectl get db example-db -n team-a -o jsonpath='{.status.connection}'; echo
kubectl get secret example-db-app -n team-a -o go-template='{{range $k, $v := .data}}{{$k}} {{end}}'; echo   # host、port、dbname、username、password など
kubectl exec -n team-a example-db-1 -c postgres -- psql -U postgres -c '\l loan'
```

アプリは、この Secret を読んで DB に接続します(Ch5-3)。

## 3. API の決まりを確かめる

XRD に書いた決まりは、Kubernetes の API が確かめます。誤った値は、作る前に断られます。

```bash
# 大きさは small か medium だけ
kubectl apply -n team-a -f - <<'EOF'
apiVersion: platform.example.com/v1alpha1
kind: Database
metadata:
  name: too-large
spec:
  size: large
EOF
# → spec.size: Unsupported value: "large": supported values: "small", "medium"

# DB の名前は、作った後には変えられない
kubectl patch db example-db -n team-a --type merge -p '{"spec":{"databaseName":"other"}}'
# → spec.databaseName: Invalid value: "other": databaseName は作った後に変えられません
```

## 4. Kafka とトピックを作る

```bash
kubectl apply -n team-a -f - <<'EOF'
apiVersion: platform.example.com/v1alpha1
kind: MessageBroker
metadata:
  name: example-broker
spec:
  size: small
  topics:
    - name: loan-application-events
EOF
kubectl get mb -n team-a -w   # READY が True になるまで待つ(2〜3 分)
crossplane resource trace messagebroker example-broker -n team-a
```

`MessageBroker` 1 つから、Strimzi の `Kafka`、`KafkaNodePool`、`KafkaTopic` と、`NetworkPolicy` が作られます。`NetworkPolicy` は、Istio の ambient で Kafka に接続するためのものです(Ch2-4 で chart に入れていたもの)。アプリチームは、この事情を知らなくても済みます。

トピックを足してみます。

```bash
kubectl patch mb example-broker -n team-a --type merge \
  -p '{"spec":{"topics":[{"name":"loan-application-events"},{"name":"loan-audit-events","partitions":3}]}}'
kubectl get kafkatopics -n team-a   # example-broker-loan-audit-events が増える
```

一覧から消すと、トピックも消えます。

## 5. 片付ける

先に XR を消し、消え終わってから名前空間を消します。

```bash
kubectl delete db,mb --all -n team-a   # 消え終わるまで待つ(1 分ほど)
kubectl delete namespace team-a
```

XR を消すと、Crossplane が作ったリソース(CloudNativePG の `Cluster` など)も消えます。DB のデータ(PVC)も消えます。

`MessageBroker` の Composition は、Crossplane の `Usage` で消す順序を決めています(`KafkaTopic` → `Kafka` → `KafkaNodePool`)。`KafkaTopic` には Strimzi の finalizer が付いていて、Topic Operator がブローカーからトピックを消してから finalizer を外すためです。名前空間をいきなり消すと、Topic Operator も同時に消えるので、`KafkaTopic` が消えずに名前空間の削除が止まります。止まったときは、finalizer を手で外します。

```bash
kubectl get kafkatopics -n team-a -o name \
  | xargs -r -n1 kubectl patch -n team-a --type json -p '[{"op":"remove","path":"/metadata/finalizers"}]'
```

## 補足

- **Composition の選び方**: XR に `spec.crossplane.compositionSelector` を書かないと、XRD の既定(`defaultCompositionRef`)の `*-local` が使われます。たとえばクラウドの DB を作る Composition(ラベル `provider: aws`)をプラットフォームチームが用意すれば、アプリチームは `compositionSelector.matchLabels.provider: aws` と書くだけで、同じ `Database` をクラウドに作れます。接続情報の形(`status.connection`)は変わらないので、アプリの設定は変えずに済みます。
- **XR を直接作るのは練習だけ**: 実際の環境では、XR も環境リポジトリに書き、Argo CD に作らせます(Ch5-3)。
