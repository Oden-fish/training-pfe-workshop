# Ch6-1. 自分用の開発環境を API で作る

Ch5 では、データサービス(DB、キャッシュ、Kafka)をプラットフォームの API にしました。Ch6 では、それを組み合わせて、**アプリチームのメンバーが自分用の開発環境を、必要なときに作って、使い終わったら消せる**ようにします。

開発環境は、vCluster(ホストのクラスターの 1 つの名前空間の中で動く、仮想の Kubernetes クラスター)に、与信審査アプリを入れたものです。メンバーは自分のクラスターを持てるので、ほかの人の作業を気にせずに、アプリを入れ替えたり、`kubectl` で自由に操作したりできます。

```
アプリチームのメンバー                  プラットフォームチーム(Composition environments-vcluster)
Environment dev1          ─────────▶   名前空間 env-dev1
  app.enabled: true                      ├── vCluster dev1(仮想のクラスター)
  app.tags:                              │     └── 与信審査アプリ(4 つのサービス)
    status: sha-1a2b3c4                  ├── Database / KeyValueStore / MessageBroker(Ch5 の API)
                                         └── HTTPRoute → http://env-dev1.localhost:8080/
```

| 節 | 内容 |
|---|---|
| Ch6-1(この節) | 開発環境の API(`Environment`)を、kubectl で使ってみる |
| [Ch6-2](02-dev-portal.md) | 開発者ポータルの画面から、開発環境を作る |

## 前提

- Ch5 の状態(Crossplane とプラットフォームの API)。
- メモリ: 開発環境 1 つ(アプリあり)で、Pod のメモリの requests が約 2.4 GB 増えます(Pod 11 個)。KinD のノードが 8 GB のときは、Ch5 の環境は dev だけにしてください(Ch4 の 3 環境と同時には動きません。staging と production は、環境リポジトリから `envs/staging/` と `envs/production/` を外す PR で消します)。開発環境は 1 人 1 つにしてください。
- 作るのにかかる時間は、2〜5 分です(クラスターの負荷によります)。

## 1. プラットフォームを更新する

Ch6 で使うものは、`training-pfe-platform-gitops` と `training-pfe-platform-apis` の新しいバージョンに入っています。Argo CD が、次のものを入れます。

| リソース | 内容 |
|---|---|
| `Provider` `crossplane-contrib-provider-helm` | Crossplane から Helm の chart を入れる Provider。vCluster と、vCluster の中のアプリを入れる |
| `ClusterProviderConfig` `in-cluster` | provider-helm が、ホストのクラスターに chart を入れるときの設定 |
| `EnvironmentConfig` `platform-settings` | 開発環境の Composition が読む、クラスターの設定(イメージのレジストリ、アプリの chart の既定のバージョン、Gateway、ホスト名) |
| `Configuration` `platform-apis` | `Environment` の API が増えたバージョン |

`training-pfe-workshop` の Dev Container で実行します。まず、最新の手順とツールを取り込みます。

```bash
git pull
```

VS Code のコマンドパレットで **Dev Containers: Rebuild Container** を実行します(Ch6 で使う `vcluster` コマンドが入ります)。

root の Application を作り直します(失敗したときに試し直す設定が増えています)。

```bash
make gitops
```

数分待ってから確かめます。

```bash
make platform-apis
```

```
NAME                                                            INSTALLED   HEALTHY   PACKAGE                                                      AGE
provider.pkg.crossplane.io/crossplane-contrib-provider-helm     True        True      xpkg.crossplane.io/crossplane-contrib/provider-helm:v1.5.0   3m
...
NAME                                  ESTABLISHED   OFFERED   AGE
databases.platform.example.com        True                    1d
environments.platform.example.com     True                    3m
keyvaluestores.platform.example.com   True                    1d
messagebrokers.platform.example.com   True                    1d
```

## 2. 開発環境を作る

アプリチームのメンバーの立場で、開発環境を作ります。**1 つの名前空間に作れる開発環境は 1 つだけ**です(vCluster の制約)。自分用の名前空間を作ってから、その中に `Environment` を作ります。

```bash
kubectl create namespace env-dev1
kubectl apply -n env-dev1 -f - <<'EOF'
apiVersion: platform.example.com/v1alpha1
kind: Environment
metadata:
  name: dev1
spec:
  app:
    enabled: true
EOF
```

メンバーが書いたのは、「アプリを入れる」だけです。vCluster、DB、Kafka のことは何も書いていません。

```bash
kubectl get env -n env-dev1 -w   # READY が True になるまで待つ(2〜5 分。Ctrl+C で終わる)
```

```
NAME   APP    URL                               SYNCED   READY   RESPONSIVE   COMPOSITION             AGE
dev1   true   http://env-dev1.localhost:8080/   True     True    True         environments-vcluster   4m50s
```

待っている間に、何が作られていくかを見ます。

```bash
crossplane resource trace environment dev1 -n env-dev1
```

```
NAME                                                     SYNCED   READY   STATUS
Environment/dev1 (env-dev1)                              True     False   Creating: Unready resources: app, ...
├─ Release/dev1-vcluster (env-dev1)                      True     True    Available
├─ ProviderConfig/dev1-vcluster (env-dev1)               -        -
├─ Database/dev1-db (env-dev1)                           True     False   Creating: ...
├─ KeyValueStore/dev1-cache (env-dev1)                   True     True    Available
├─ MessageBroker/dev1-broker (env-dev1)                  True     False   Creating: ...
├─ HTTPRoute/dev1 (env-dev1)                             -        -
...
```

Composition は、次の順に作ります。

1. vCluster(provider-helm の `Release` で、vCluster の chart を入れる)と、DB、キャッシュ、Kafka(Ch5 の API)。
2. それらの準備ができたら、vCluster の中に与信審査アプリの chart を入れる(`Release` `dev1-app`)。
3. ホストの共有の Gateway から、アプリの画面に届く `HTTPRoute` を作る。

DB や Kafka は、vCluster の中ではなく、ホストの名前空間に作ります。vCluster の中に CloudNativePG や Strimzi のオペレーターを入れると重いため、ホスト側のものを vCluster に見せています(接続情報の Secret とサービスを、vCluster に同期する)。

## 3. 開発環境を使う

ブラウザで `http://env-dev1.localhost:8080/` を開きます(`kubectl get env` の `URL`)。与信審査のポータルが表示されます。通しの確認もできます。

```bash
make smoke BASE_URL=http://env-dev1.localhost:8080
```

vCluster の中に入ってみます。`vcluster connect` は、vCluster の kubeconfig を使ってコマンドを実行します(`Environment` の `status.connectCommand` にも書いてあります)。

```bash
vcluster connect dev1 -n env-dev1 -- kubectl get namespaces
vcluster connect dev1 -n env-dev1 -- kubectl get pods -n default
```

vCluster の中から見ると、名前空間は `default` などだけで、自分のアプリの Pod しかありません。ホストのクラスターの Argo CD や、ほかの人の開発環境は見えません。一方、ホストから見ると、vCluster の中の Pod は、ホストの名前空間 `env-dev1` に、名前を変えて置かれています。

```bash
kubectl get pods -n env-dev1
```

```
NAME                                                     READY   STATUS    RESTARTS   AGE
dev1-0                                                   1/1     Running   0          5m      ← vCluster のコントロールプレーン
dev1-db-1                                                1/1     Running   0          5m      ← DB(ホスト側)
loan-application-service-xxxxx-x-default-x-dev1          1/1     Running   0          2m      ← vCluster の中の Pod
...
```

## 4. 自分のサービスのイメージを試す

開発環境の目的は、自分が変更したサービスを、ほかのサービスと一緒に動かして試すことです。`app.tags` に、サービスごとのイメージのタグを書きます。省略したサービスは、chart の既定のタグのままです。

例として、`loan-status-service` を手元で作ったイメージ(Ch2 と同じ `make image IMAGE_TAG=dev`)に差し替えます。

```bash
# training-pfe-loan-status-service の Dev Container で
make image IMAGE_TAG=dev
```

```bash
# training-pfe-workshop の Dev Container で
make load-dev-images SERVICES=loan-status-service
kubectl patch env dev1 -n env-dev1 --type merge -p '{"spec":{"app":{"tags":{"status":"dev"}}}}'
vcluster connect dev1 -n env-dev1 -- kubectl get deploy -n default \
  -o custom-columns='DEPLOYMENT:.metadata.name,IMAGE:.spec.template.spec.containers[0].image'
```

vCluster の中の Pod も、実際にはホストの KinD のノードで動くので、`make load-dev-images` でノードに入れたイメージを使えます。CI が push したイメージを使うときは、タグに `sha-<短い SHA>` を書きます。

## 5. 開発環境を消す

```bash
kubectl delete env dev1 -n env-dev1
kubectl get releases.helm.m.crossplane.io,mb,db,kvs -n env-dev1   # 何も無くなるまで待つ(1〜2 分)
kubectl delete namespace env-dev1
```

`Environment` を消すと、Crossplane が作ったものをまとめて消します。アプリ → vCluster の順に消すように、Composition に `Usage` を書いています(先に vCluster が消えると、provider-helm がアプリを消せなくなるため)。

> 名前空間を先に消さないでください。Kafka のトピック(`KafkaTopic`)が消えずに残り、名前空間が `Terminating` のまま止まります(Ch5-2 の片付けと同じ理由です)。

## 補足

- **1 つの名前空間に 1 つ**: vCluster は、1 つの名前空間に 1 つしか置けません。開発環境の URL も、名前空間の名前(`env-dev1.localhost`)から作ります。この「名前空間を作ってから作る」「消した後に名前空間を消す」手間を、Ch6-2 のポータルが肩代わりします。
- **`app.enabled: false`**: アプリもデータサービスも入れず、空の vCluster だけを作ります。Kubernetes の練習や、自分で chart を入れて試すときに使います。作った後に `app.enabled` は変えられません。
- **アプリの chart のバージョン**: 既定は `platform-settings` の `appChartVersion`(`training-pfe-platform-gitops` の `bootstrap/values.yaml`)です。`app.chartVersion` で、開発環境ごとに変えられます。
- **書籍との違い**: 書籍では、Crossplane の Claim と provider-helm で、vCluster と Bitnami の chart を入れていました。ここでは、Crossplane v2 の名前空間の XR を使い、データサービスは Ch5 の API(CloudNativePG、Strimzi、Valkey)で作ります。
