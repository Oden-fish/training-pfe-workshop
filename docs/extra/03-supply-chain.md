# 追加3. CI で作ったイメージだけを動かす(脆弱性の検査、署名、SBOM)

[追加2](02-kyverno.md) では、自分たちのレジストリのイメージだけを使うようにしました。しかし、レジストリに push できる人やトークンがあれば、CI を通さずに作ったイメージも置けてしまいます。また、CI で作ったイメージにも、使っているライブラリの脆弱性が入ります。

この章では、次の 3 つを CI に足し、最後に**「署名の無いイメージは動かさない」**ようにします。

| すること | 道具 | 答えられるようになる問い |
|---|---|---|
| 脆弱性の検査 | Trivy | このイメージに、危険だと分かっている部品が入っていないか |
| SBOM(部品の一覧)の作成 | Syft | 新しい脆弱性が見つかったとき、どのイメージに影響があるか |
| 署名 | cosign | このイメージは、本当に自分たちの CI で作ったものか |

## 仕組み

```
サービスの CI(make image scan sign)                         クラスター
  image ─▶ scan ─▶ sign                                        Argo CD ─▶ Pod を作る
    │       │       └─ 署名と SBOM をレジストリに付ける                       │
    │       └─ CRITICAL があれば、ここで止まる(署名されない)                ▼
    ▼                                                          Kyverno が、公開鍵で署名を確かめる
  レジストリ ◀──────────────────────────────── 署名と SBOM を読む ──┘
```

`scan` を通ったイメージにだけ署名するので、**署名は「CI の検査を通った」という印**になります。

署名は、イメージのタグではなく、中身から計算した値(ダイジェスト)に付きます。同じタグで別のイメージを push しても、署名は引き継がれません。逆に、Ch4-4 のリリースのように、同じイメージに `1.0.0` のタグを追加したときは、署名もそのまま使えます。

## 前提

- [追加2](02-kyverno.md) の 1. まで終わっていること。
- 4 つのサービスの CI(GitHub Actions)が、イメージを push できること(Ch3)。
- `gh auth status` で、GitHub にログインしていること。

## 1. 脆弱性を調べる

まず手元で試します。

```bash
cd ~/work/training-pfe-loan-notification-service
make image scan
```

初回は、道具と脆弱性のデータベースを取得するので、数分かかります(Java のサービスでは、さらに 1 GB を超えるデータベースを使います)。

基準は `CRITICAL`(最も重いもの)で、直し方(新しいバージョン)があるものだけです。もう 1 段階広げると、結果が変わります。

```bash
make scan SCAN_SEVERITY=HIGH,CRITICAL
```

`HIGH` がいくつか出るかもしれません。多くは、Go やベースイメージを新しくすると消えます。

> **基準をどこに置くか**は、チームで決めることです。厳しくしすぎると、自分たちでは直せないもので CI が毎日止まり、やがて誰も結果を見なくなります。この教材では `CRITICAL` だけで止め、`HIGH` は見るだけにしています。
>
> 影響が無いと確かめたものは、リポジトリに `.trivyignore` を置いて CVE の番号と理由を書くと、対象から外せます。

`application` のサービスでは、この検査を入れたときに Tomcat の `CRITICAL` が見つかり、Spring Boot を 4.2.0 から 4.2.1 に上げて直しました。アプリのコードは 1 行も変えていません。**何もしていなくても、時間がたつと脆弱性は増えていきます。**

## 2. 署名の鍵を作る

```bash
cd ~/work/training-pfe-workshop
make signing-key
```

鍵の組(秘密鍵と公開鍵)を作り、使う場所に登録します。

| 登録先 | 内容 | 使い道 |
|---|---|---|
| 4 つのサービスの GitHub のシークレット | 秘密鍵とパスワード | CI が署名する |
| クラスターの ConfigMap `kyverno/cosign-public-key` | 公開鍵 | Kyverno が確かめる |
| クラスターの Secret `ci/cosign-key`(Tekton を入れているとき) | 秘密鍵とパスワード | Tekton の CI が署名する |

手元では `.signing/` に残ります(`.gitignore` に入れてあります)。もう一度実行すると、同じ鍵を登録し直します。**消すと、それまでの署名を付け足せなくなる**ので、勉強会の間は残しておいてください。

> 会社で使うときは、秘密鍵を手元に置かず、クラウドの KMS などに置きます。cosign には、鍵を持たずに GitHub Actions の身元で署名する方法(keyless)もあります。その場合は、イメージの名前などが、公開の記録(Rekor)に残ります。この教材では、外部に記録を残さず、仕組みも追いやすいように、鍵を使っています。

## 3. CI で署名する

GitHub の **Actions** で、4 つのサービスの `main` の最新の実行を開き、**Re-run all jobs** をクリックします。publish のジョブのログに、`make scan` の結果と、`署名する: docker.io/<namespace>/loan-...` が出ます。

できたイメージのタグを調べて、署名と SBOM を確かめます。

```bash
cd ~/work/training-pfe-workshop
make verify-image IMAGE=docker.io/<namespace>/loan-status-service:sha-xxxxxxx
```

エラーが出なければ、署名も SBOM も正しく付いています。署名していない古いタグを指定すると、失敗します。

SBOM の中身を見てみます。

```bash
cd ~/work/training-pfe-loan-notification-service
make image sbom
jq -r '.components[] | "\(.name) \(.version)"' bin/sbom.cdx.json | sort | head -30
```

「ライブラリ X の 1.2 に脆弱性が見つかった」と聞いたときに、ビルドし直さずに、どのイメージに入っているかを調べられます。

## 4. クラスターで署名を確かめる(記録だけ)

公開鍵を登録したので、署名のルールを入れます。

```bash
make gitops    # 「イメージの署名のルール: true」と出る
kubectl get imagevalidatingpolicies
```

はじめは記録だけです。このルールは、Pod や Deployment を**作るときと変えるとき**に調べます。すでに動いているものを、定期的に調べ直すことはしません。レジストリへの問い合わせが増え、Docker Hub の回数の制限に届くためです。

3 つの環境のイメージが、署名されているかを調べます。

```bash
make environments   # 環境ごとのイメージ
make verify-image IMAGE=docker.io/<namespace>/loan-status-service:<タグ>
```

dev は、3. で CI を動かしたので署名済みです。staging と production は、以前に作ったイメージなので、署名がありません。新しいリリースを出せば([Ch4-4](../ch4/04-release-flow.md))、署名済みのイメージになります。いまのイメージをそのまま使うときは、手元で検査して署名します。

```bash
docker login
export COSIGN_PRIVATE_KEY="$(cat ~/work/training-pfe-workshop/.signing/cosign.key)"
export COSIGN_PASSWORD="$(cat ~/work/training-pfe-workshop/.signing/cosign.password)"
cd ~/work/training-pfe-loan-status-service
make scan sign REGISTRY=docker.io/<namespace> IMAGE_TAG=<タグ>
```

4 つのサービスで、同じように行います。終わったら、`unset COSIGN_PRIVATE_KEY COSIGN_PASSWORD` で消します。

> `application` の古いイメージは、1. で書いた Tomcat の脆弱性があるので、`make scan` で止まります。これは正しい動きです。新しいイメージでリリースし直してください。

## 5. 署名の無いイメージを止める

すべての環境が署名済みになったら、`training-pfe-platform-gitops` の PR で、止める設定に変えます。

```yaml
# bootstrap/values.yaml
policies:
  signatures:
    enforce: true
```

反映されたら、署名の無い古いイメージを動かしてみます。`<古いタグ>` は、Docker Hub のタグの一覧から、この章より前に作られたものを選びます。

```bash
kubectl get imagevalidatingpolicies -o custom-columns=NAME:.metadata.name,ACTIONS:.spec.validationActions
kubectl -n loan-screening-dev create --dry-run=server -f - <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: unsigned
  labels: { app.kubernetes.io/name: unsigned, app.kubernetes.io/instance: unsigned }
spec:
  securityContext: { runAsNonRoot: true }
  containers:
    - { name: app, image: docker.io/<namespace>/loan-status-service:<古いタグ> }
EOF
```

`CI の鍵で署名されていないイメージです` と出て、作れません。`<古いタグ>` を署名済みのタグに変えると、`pod/unsigned created (server dry run)` になります(`--dry-run=server` なので、実際には作りません)。

## 6. 考えてみる

- この署名は「CI の検査を通った」ことを示します。では、CI の設定やサービスのコードを、悪意のある人が書き換えたらどうなるでしょうか。PR のレビューと、ブランチの保護が、署名の前提になっています。
- 署名した後に、新しい脆弱性が見つかることもあります。デプロイの前の検査だけでは足りません。動いているイメージを、誰が、どのくらいの間隔で調べ直すとよいでしょうか。
- 止まったイメージも、レジストリには残ります(検査は push の後に行うため)。それでも動かせないのは、どこで止めているからでしょうか。

## 元に戻す

`policies.signatures.enforce` を `false` に戻す PR を出すと、記録だけになります。ルールごと消すときは、公開鍵を消してから `make gitops` を実行します。

```bash
kubectl -n kyverno delete configmap cosign-public-key
make gitops
```

## うまくいかないとき

| 症状 | 確認すること |
|---|---|
| CI のログに `署名の鍵(COSIGN_PRIVATE_KEY)が無いので、署名しません` と出る | `make signing-key` を実行したか。サービスのリポジトリの **Settings → Secrets and variables → Actions** に `COSIGN_PRIVATE_KEY` があるか |
| `make scan` が CI で失敗する | ログの表の **Fixed Version** に、直ったバージョンがある。ライブラリかベースイメージを上げる。署名も promote もされないので、環境は前のバージョンのまま動き続ける |
| 署名したはずのイメージが `署名されていない` になる | 鍵を作り直していないか。`make verify-image` で確かめる。違う鍵で署名していると `accepted signatures do not match threshold` と出る |
| Pod の作成が `TOOMANYREQUESTS` で失敗する | Docker Hub の回数の制限。Kyverno は、署名を確かめるためにレジストリに問い合わせる。時間をおくか、`policies.signatures.enforce` を `false` に戻す |
| private のリポジトリのイメージで失敗する | Kyverno がレジストリにログインできていない。この教材は、public のイメージを前提にしている |

## 補足

- GitHub を使わないときも、同じ `make image scan sign` を Tekton で動かせます(`training-pfe-platform-pipelines` の `make run`)。先に `make signing-key GITHUB=false` を実行しておきます。
- 署名と SBOM は、イメージとは別のものとしてレジストリに入ります(OCI の referrers)。Docker Hub の画面では、タグの一覧に `sha256-...` という名前で見えることがあります。
- Kyverno はタグをダイジェストに置き換えることもできますが、使っていません。Git に書いた内容とクラスターの内容が変わり、Argo CD が「違いがある」と判断するためです。そのため、確かめた直後にタグが別のイメージに付け替えられる、というわずかな隙間が残ります。
