# 追加2. Kyverno で、環境に入れてよいものを決める

Ch4 からは、環境に何を出すかを PR で決めています。では、その PR に「root で動くコンテナ」や「どこから来たか分からないイメージ」が入っていたら、どこで気づけるでしょうか。レビューする人が毎回気づくのは無理があります。

この章では、守ってほしいことを**ルール(ポリシー)としてコードに書き**、機械に調べさせます。使うのは [Kyverno](https://kyverno.io/) です。

ルールは 3 つです。

| ルール | 内容 | 理由 |
|---|---|---|
| `require-labels` | ラベル `app.kubernetes.io/name` と `app.kubernetes.io/instance` を付ける | 何のための Pod かを、後から調べられるようにする |
| `require-run-as-non-root` | コンテナを root で動かさない | 乗っ取られたときの被害を小さくする |
| `restrict-image-registries` | イメージは、自分たちのレジストリと、許可した取得元からだけ使う | 確認していないイメージを入れない |

## 仕組み

同じルールを、**マージする前**と**クラスターに入るとき**の 2 か所で使います。

```
training-pfe-platform-policies(ルールとテスト。タグ v0.1.0)
   │
   ├─ ① PR で調べる ─▶ 環境リポジトリの CI(make policy)
   │                     早く気づける。直すのは PR を出した人
   │
   └─ ② クラスターで調べる ─▶ Argo CD がルールを入れ、Kyverno が調べる
                               PR を通らない変更も止められる。最後の砦
```

①だけでは、`kubectl` で直接入れたものや、Crossplane が作ったものを調べられません。②だけでは、マージした後に「デプロイできない」と分かることになります。両方あると、ふだんは①で気づき、②は素通りします。

ルールの対象は、`loan-screening-*` の名前空間(与信審査アプリの環境)だけです。Istio や Argo CD など、プラットフォームの部品には影響しません。

## 前提

- [Ch4-3](../ch4/03-change-by-pr.md) まで終わり、dev 環境が `Healthy` であること。
- メモリに余裕が無いときは、監視スタックや Knative を止めておくこと([追加1](01-backstage.md) の「前提」と同じ)。Kyverno が使うメモリは、合わせて約 500 MB です。
- Ch2 を以前の教材で終えているときは、`make data-operators` をもう一度実行すること。Kafka の Pod を root で動かさない設定が、後から加わったためです。Kafka の Pod が作り直されるので、数分かかります。

## 1. Kyverno とルールを入れる

```bash
make kyverno   # Kyverno 本体
make gitops    # Kyverno が入ったことを調べて、ルールの Application を作る
```

`make gitops` の出力に `ポリシー(Kyverno): true` と出ます。ルールが入ったことを確かめます。

```bash
kubectl -n argocd get application platform-policies
kubectl get validatingpolicies
```

3 つのルールが `READY` の `true` になれば成功です。

## 2. ルールを読む

`training-pfe-platform-policies` の `baseline/require-run-as-non-root.yaml` を開いてみてください。大事なところは 3 つです。

```yaml
spec:
  validationActions: [Audit]        # 違反を記録するだけ。止めるときは Deny
  matchConditions:                  # どれを調べるか
    - name: loan-screening-environments
      expression: request.namespace.startsWith("loan-screening-")
  validations:                      # 何を満たすべきか
    - expression: size(variables.violating) == 0
```

条件は CEL という短い式で書きます。Kubernetes 自身の `ValidatingAdmissionPolicy` と同じ書き方です。

ルールは Pod に対して書いていますが、Deployment や、Ch8 の `Rollout` にも同じルールが効きます。Kyverno が自動で作るためです(`autogen`)。これが無いと、Deployment は作れるのに Pod だけが作れない、という分かりにくい止まり方になります。

## 3. まず記録だけして、様子を見る

いまの設定は `Audit`(記録だけ)です。すでに動いているものが、ルールを満たしているかを見ます。

```bash
make policy-report
```

`違反はありません` と出れば、止める設定に進めます。違反があれば、名前空間、対象、ルール、理由が出ます。Kafka の Pod(`loan-kafka-...`)が出たときは、「前提」の `make data-operators` を実行してください。

わざと違反するものを入れてみます。

```bash
kubectl -n loan-screening-dev create deployment nginx --image=nginx:1.29
make policy-report    # 結果がそろうまで 1 分ほどかかる
```

作れてしまいますが、記録には残ります。見終わったら消します。

```bash
kubectl -n loan-screening-dev delete deployment nginx
```

> いきなり止める設定にすると、いま動いているものが、次の更新のときに突然止まります。**まず記録して、違反を無くしてから止める**のが、ルールを入れるときの基本です。

## 4. PR で気づく

環境リポジトリで、許可していないイメージを使う PR を作ってみます。

```bash
cd ~/work/training-pfe-loan-screening-environments
git switch main && git pull
make policy REGISTRY=docker.io/<namespace>    # いまの 3 つの環境。すべて OK になる
git switch -c try-policy
```

`envs/dev/values.yaml` に、次の 2 行を足します(`featureFlags:` がすでにあれば、その下に `image:` だけを足します)。

```yaml
featureFlags:
  image: docker.io/library/nginx:1.29
```

```bash
make policy REGISTRY=docker.io/<namespace>
# ... 許可していない取得元のイメージです: docker.io/library/nginx:1.29
# NG: ルールを満たしていない環境があります: dev
```

このまま PR を出すと、CI も同じ理由で失敗します。手元と CI が、同じ `make policy` を呼ぶためです。確かめたら、PR は閉じて、ブランチも消してください。

> CI が `REGISTRY=<...> を指定してください` で失敗するときは、環境リポジトリに変数 `IMAGE_REGISTRY` と `IMAGE_NAMESPACE` がありません。`training-pfe-workshop` で `bash scripts/setup-ci.sh` をもう一度実行してください。

## 5. クラスターで止める

違反が無いことを確かめたので、止める設定に変えます。これもクラスターを直接変えずに、`training-pfe-platform-gitops` の PR で行います。

```yaml
# bootstrap/values.yaml
policies:
  enforce: true
```

マージして 3 分ほど待つと、反映されます。3. と同じことを試します。

```bash
kubectl get validatingpolicies -o custom-columns=NAME:.metadata.name,ACTIONS:.spec.validationActions
# ACTIONS が [Deny] になっていることを確かめてから
kubectl -n loan-screening-dev create deployment nginx --image=nginx:1.29
```

今度は `denied the request` と、違反したルールの理由が出て、作れません。対象でない名前空間では作れます。

```bash
kubectl -n default create deployment nginx --image=nginx:1.29
kubectl -n default delete deployment nginx
```

## 6. 考えてみる

- ルールを持っているのはプラットフォームチームで、直すのはアプリチームです。アプリチームが「なぜ止まったか」を自分で分かるように、何が書いてあるとよいでしょうか。ルールの `messageExpression` を見てください。
- どうしてもルールを守れないもの(外部の製品など)は、どう扱いますか。Kyverno には例外(`PolicyException`)があります。この教材では、プラットフォームチームだけが書ける名前空間 `kyverno` に置いたものだけを有効にしています。
- ルールの新しいバージョンは、どの順番で広げると安全でしょうか(`training-pfe-platform-policies` の README の「バージョン」)。

次の[追加3](03-supply-chain.md)では、「自分たちのレジストリにあるイメージ」が、本当に自分たちの CI で作ったものかを確かめます。

## 元に戻す

`policies.enforce` を `false` に戻す PR を出すと、記録だけになります。Kyverno ごと消すときは、次のとおりです。

```bash
make undeploy-kyverno
make gitops    # ルールの Application を作らない設定に戻す
```

## うまくいかないとき

| 症状 | 確認すること |
|---|---|
| アプリの Pod が作られず、イベントに `failed calling webhook` と出る | Kyverno が動いているか(`kubectl -n kyverno get pods`)。Kyverno に問い合わせできないときは、ルールを確かめられないので、`loan-screening-*` の Pod を作れない。急ぐときは `make undeploy-kyverno` |
| `許可していない取得元のイメージです` が、自分たちのイメージで出る | `kubectl -n kyverno get configmap platform-policy-settings -o yaml` の `appRegistry` が、イメージの取得元と同じか。`make gitops` が渡す `APP_REGISTRY` で決まる |
| `nginx` のように短く書いたイメージが違反になる | `docker.io/library/nginx` のように、取得元から書く。省略すると、どこから取得するかがマニフェストだけでは分からないため |
| dev の PR が、CI の失敗を待たずにマージされた | dev への更新は自動でマージする設定のため。違反していれば、クラスターの Kyverno が止め、Argo CD の画面に理由が出る |
| 違反しているのに、`make policy-report` に出ない | 記録がそろうまで少し時間がかかる。1 分ほど待つ |

## 補足

- この教材のルールは、`policies.kyverno.io/v1` の `ValidatingPolicy` で書いています。インターネット上の例に多い `ClusterPolicy` は非推奨で、今後のリリースで削除される予定です。
- Kyverno は、大きく分けて 4 つの部品でできています。この教材では、リソースを作るときの検査(admission controller)と、記録(reports controller)だけを動かしています。
