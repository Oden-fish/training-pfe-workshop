# 追加1. Backstage で、カタログとテンプレートを用意する

Ch6 では、小さな開発者ポータルを自分たちで作り、画面の裏側で「プラットフォームの API を呼んでいるだけ」であることを見ました。この章では、開発者ポータルのフレームワークである [Backstage](https://backstage.io/) を使います。

| | Ch6 の自作のポータル | Backstage |
|---|---|---|
| 作り方 | 画面も API も、自分たちで書く | フレームワークに、プラグインと設定を足す |
| 主な役割 | 開発環境を作る | サービスの一覧(カタログ)と、定型の作業(テンプレート) |
| クラスターを変える方法 | Kubernetes の API を直接呼ぶ | Git に PR を出す。反映は Argo CD に任せる |
| 保守 | 小さいので楽 | 毎月のリリースに追従する必要がある |

この章で使う機能は、次の 2 つです。

- **カタログ**: どんなサービスと API があり、誰が持っていて、何に依存しているか。
- **Software Template**: 画面のフォームに入力すると、環境リポジトリに「データベースなどを追加する PR」を出す。

## 仕組み

```
各サービスのリポジトリ                                       環境リポジトリ
  catalog-info.yaml ──┐                                       envs/dev/infrastructure/scoring-db.yaml
  api/openapi.yaml  ──┤ ① 定期的に読む                          ▲ ② PR を出す     │ ③ マージしたら反映
                      ▼                                         │                 ▼
                   Backstage ── カタログ ── テンプレート ────────┘              Argo CD ─▶ XR(Database)
                                                                                                │ ④
                                                                                                ▼
                                                                              Crossplane ─▶ PostgreSQL
```

②から後は、Ch5-3 で手作業でやったことと同じです。Backstage がするのは、**正しい形の YAML を書いて PR を出すところまで**です。クラスターを変える権限は持っていません。

## 前提

- [Ch5-3](../ch5/03-environments.md) まで終わり、dev 環境が `Healthy` であること。
- 監視スタック(Ch9-1)と Knative(Ch8-3、Ch9-3)は、メモリを空けるために止めておくこと。止め方は次のとおりです(入れていないものは飛ばします)。

```bash
make undeploy-eventing    # Ch9-3
make undeploy-knative     # Ch8-3
make observability-stop   # Ch9-1(止めるだけ。make observability で戻る)
```

- 4 つのサービスのリポジトリの `main` に、`catalog-info.yaml` があること。

## 1. Backstage を入れる

```bash
make backstage
```

終わったら `http://backstage.localhost:8080/` を開き、**Enter** をクリックします。ゲストとしてログインします(アプリチームの 1 人として扱われます)。

> 勉強会では、参加者ごとの設定を減らすためにゲストでログインしています。会社で使うときは、GitHub や Entra ID などのログインにします。

## 2. カタログを見る

最初のページに、与信審査アプリの 4 つのサービスが並びます。

1. 左の **Owned** は「自分のチームが持つもの」、**All** は「すべて」です。
2. **申込ポータル** をクリックします。**Consumed APIs** で、ポータルが呼んでいる 3 つの API が分かります。右の **View Source** から、GitHub のリポジトリに移れます。
3. 左のメニューの **APIs** から **申込受付 API** を開き、**Definition** を見ます。API の仕様(OpenAPI)が、読みやすい形で出ます。

この情報は、各サービスのリポジトリの `catalog-info.yaml` に書かれています。

```bash
cat ~/work/training-pfe-loan-application-service/catalog-info.yaml
```

```yaml
kind: Component
metadata:
  name: loan-application-service
  title: 申込受付サービス
spec:
  type: service
  owner: team-app          # 持ち主のチーム
  system: loan-screening   # どのシステムの一部か
  providesApis:
    - loan-application-api
```

一覧を別の場所で管理すると、すぐに実際と合わなくなります。コードと同じリポジトリに置き、コードと同じ PR で直せるようにするのが、Backstage のカタログの考え方です。

## 3. PR を出すためのトークンを登録する

テンプレートが環境リポジトリに PR を出すには、GitHub のトークンが要ります。種類は [Ch4-4](../ch4/04-release-flow.md) と同じです(環境リポジトリだけを対象にした fine-grained personal access token。権限は **Contents** と **Pull requests** の Read and write)。Ch4 のトークンが手元に無ければ、同じ手順で作り直します。

```bash
make backstage-token
```

トークンの入力を求められるので、貼り付けて Enter を押します(画面には出ません)。クラスターの Secret に入り、Backstage が作り直されます。データをメモリに置いているので、ブラウザーではもう一度ログインします。

## 4. テンプレートで、データベースを追加する

審査のスコアを計算するサービスを新しく作ることになり、専用のデータベースが必要になった、とします。

1. 左のメニューの **Create** を開き、**環境にデータサービスを追加する** の **Choose** をクリックします。
2. 次のように入力し、**Review**、**Create** の順にクリックします。

| 項目 | 値 |
|---|---|
| 環境 | dev |
| 種類 | データベース(PostgreSQL) |
| 名前 | `scoring-db` |
| 大きさ | small |
| データベースの名前 | `scoring` |

3. 2 つのステップが終わると、**PR を開く** が出ます。クリックして、PR の内容を見ます。ファイルが 1 つ増えています。

```yaml
# envs/dev/infrastructure/scoring-db.yaml
apiVersion: platform.example.com/v1alpha1
kind: Database
metadata:
  name: "scoring-db"
  annotations:
    argocd.argoproj.io/sync-wave: "-1"
spec:
  size: small
  databaseName: "scoring"
```

4. PR をマージし、Argo CD が反映するのを待ちます(最大で 3 分ほど。急ぐときは Argo CD の画面で **Refresh** をクリックします)。

```bash
kubectl -n loan-screening-dev get database -w
```

```
NAME         SIZE    SECRET           SYNCED   READY   COMPOSITION       AGE
loan-db      small   loan-db-app      True     True    databases-local   19d
scoring-db   small   scoring-db-app   True     True    databases-local   51s
```

`scoring-db` が `READY` になれば、データベースができています(Ctrl+C で終了)。接続先は `status.connection` に入っています。

```bash
kubectl -n loan-screening-dev get database scoring-db -o jsonpath='{.status.connection}' | jq
```

## 5. 何が変わったのかを考える

- アプリチームは、YAML の書き方も、ファイルを置く場所も知らずに、データベースを用意できました。
- それでも、変更は PR として残り、レビューを通り、Argo CD が反映しました。**画面は入口が増えただけで、流れは変わっていません。** Backstage が止まっていても、同じ PR を手で出せます。
- 入力の間違い(使えない文字など)は、PR を出す前に画面で分かります。最後の確認は、プラットフォームの API(XRD)が行います。

テンプレートの中身は `training-pfe-backstage-dev-portal` の `templates/add-data-service/` にあります。`template.yaml` がフォームと手順、`skeleton/` が作るファイルのひな形です。

## 元に戻す

追加したデータベースは、環境リポジトリで `envs/dev/infrastructure/scoring-db.yaml` を消す PR を出してマージすると、消えます(**中のデータも消えます**)。

```bash
cd ~/work/training-pfe-loan-screening-environments
git switch main && git pull
git switch -c feature/remove-scoring-db
git rm envs/dev/infrastructure/scoring-db.yaml
git commit -m "feat(dev): scoring-db を消す"
git push -u origin HEAD
gh pr create --fill
```

Backstage は、次のコマンドで消します。登録したトークンも消えます。

```bash
make undeploy-backstage
```

## うまくいかないとき

| 症状 | 確かめ方 |
|---|---|
| `make backstage` が終わらない | `kubectl -n backstage get pods`。`ImagePullBackOff` なら `versions.env` の `BACKSTAGE_TAG` と、イメージがレジストリにあるかを確かめる |
| カタログにサービスが出ない | `kubectl -n backstage logs deployment/backstage \| grep -i 'unable to read'`。リポジトリの `main` に `catalog-info.yaml` があるか。リポジトリが private のときは、トークンにそのリポジトリの **Contents** の Read-only も要る |
| ログインした後で `401` が出る | Backstage が作り直された(データはメモリにある)。ページを読み直して、もう一度ログインする |
| PR を出すステップが失敗する | 画面のログを見る。`No token available` は、手順 3 のトークンを登録していない。`Resource not accessible` や `Not Found` はトークンの権限か対象のリポジトリの間違い。`Reference already exists` は、前に出した PR のブランチ(`backstage/<環境>-<名前>`)が残っている。GitHub でブランチを消してから、やり直す |
| PR をマージしても、データベースができない | `kubectl -n argocd get application loan-screening-dev -o jsonpath='{.spec.sources[2].directory}'` に `infrastructure/*.yaml` があるか。無ければ `training-pfe-platform-gitops` が古い |

## 補足

- **データの保存先**: この教材の Backstage は、データをメモリに置きます。作り直すと、カタログは読み直されますが、テンプレートの実行の履歴は消えます。本番では PostgreSQL を使います(そのデータベースも、プラットフォームの API で用意できます)。
- **トークンの持ち主**: PR は、トークンを作った人の名前で出ます。誰がフォームに入力したかは残りません。本番では、ログインした人の権限で PR を出すか、GitHub App を使います。
- **権限**: 勉強会では、ログインした人は誰でもテンプレートを使えます。本番では、Backstage の権限の仕組み(permission framework)で制限します。
- **OpenShift では**: Red Hat Developer Hub が、Backstage にサポートとプラグインの管理を加えた製品です。カタログとテンプレートの書き方は同じです。
