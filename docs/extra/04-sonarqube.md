# 追加4. SonarQube で、コードの品質を調べる

CI ではすでに、フォーマットのチェック(`make lint`)とテスト(`make test`)を行っています。この章では、そこに**コードの解析**を足します。使うのは [SonarQube](https://www.sonarsource.com/products/sonarqube/) の Community Build(無償版)です。

| | 調べるもの | 例 |
|---|---|---|
| `make lint` | 書き方の統一 | インデント、import の順番 |
| `make test` | 動きが正しいか | 申込を受け付けると、イベントが送られる |
| `make scan`([追加3](03-supply-chain.md)) | 使っている部品の、知られている脆弱性 | 古い Tomcat |
| `make sonar`(この章) | 自分たちが書いたコードの問題 | 閉じていない接続、複雑すぎる関数、重複したコード |

大事なのは、道具の使い方よりも、**「基準を満たさなければ CI が止まる」という形で、CI のステップの 1 つになること**です。この基準を、SonarQube では **Quality Gate** と呼びます。

## 仕組み

```
CI(Tekton)                                  SonarQube(名前空間 sonarqube)
  make lint test ─▶ make sonar ── ① 解析の結果を送る ─▶ 取り込む
                        ▲                                    │ ② 基準(Quality Gate)と比べる
                        └────────── ③ 合格か、不合格か ───────┘
                   不合格なら、ここで CI が失敗する
```

勉強会の SonarQube は KinD の中にあるので、GitHub Actions からは届きません。そこで、クラスターの中で動く Tekton(Ch3-2)から使います。会社のように、GitHub Actions から届く場所に SonarQube があるときは、変数を登録するだけで、同じ `make sonar` が GitHub Actions でも動きます(「補足」を参照)。

## 前提

- [Ch3-2](../ch3/02-tekton.md) の Tekton と Pipeline が入っていること(手元から解析するだけなら不要)。
- SonarQube は、メモリを約 2 GB 使います。監視スタックや Knative などは止めておくこと([追加1](01-backstage.md) の「前提」と同じ)。

## 1. SonarQube を入れる

```bash
make sonarqube
```

イメージ(約 1 GB)の取得と、最初の起動に、5〜10 分かかります。`make` は、次のことも行います。

- admin の初期パスワードを変える(Secret `sonarqube/sonarqube-admin` に保存)
- 解析だけができるトークンを作り、Tekton が読む Secret `ci/sonarqube` に入れる

終わったら `http://sonarqube.localhost:8080/` を開き、ユーザー名 `admin` でログインします。パスワードは次のコマンドで表示します。

```bash
make sonarqube-password
```

## 2. CI で解析する

`training-pfe-platform-pipelines` で、`SONAR=true` を付けて Pipeline を動かします。

```bash
cd ~/work/training-pfe-platform-pipelines
git switch main && git pull
make install                                   # Task を新しくする
make run REPO=loan-status-service SONAR=true   # lint、test に続けて sonar を呼ぶ
tkn pipelinerun logs --last -f -n ci
```

ログの最後に、次のように出ます。

```
QUALITY GATE STATUS: PASSED - View details on http://sonarqube.sonarqube.svc:9000/dashboard?id=loan-status-service
```

画面の **Projects** に `loan-status-service` が増えています。ログの URL はクラスターの中のものなので、ブラウザーでは `http://sonarqube.localhost:8080/` から開いてください。ほかの 3 つのサービスも、`REPO` を変えて解析できます。

## 3. 結果を読む

プロジェクトを開き、**Overall Code** を見ます。

| 項目 | 内容 |
|---|---|
| Security | 攻撃に使われるおそれのある書き方 |
| Reliability | バグになりそうな書き方 |
| Maintainability | 直しにくくなる書き方(長すぎる関数、使っていない変数など) |
| Security Hotspots | 問題かどうかを、人が見て判断するところ |
| Duplications | 重複しているコードの割合 |

数字をクリックすると、コードのどの行が、なぜ問題なのか、どう直すかが出ます。1 つ選んで読み、**本当に直すべきか**を考えてみてください。SonarQube は候補を出す道具で、判断するのは人です。

## 4. 基準で止める

最初からある基準(**Quality Gates** の **Sonar way**)は、**新しく書いたコード**だけを対象にしています。もともとある問題では止まらず、増やしたときに止まります。古いコードがたくさんある現場でも、今日から始められるようにするためです。

わざと問題のあるコードを足して、止まることを確かめます。手元から解析するので、先にクラスターの SonarQube につなぎます。

```bash
# ターミナル 1
kubectl -n sonarqube port-forward service/sonarqube 9000:9000
```

```bash
# ターミナル 2
export SONAR_HOST_URL=http://localhost:9000
export SONAR_TOKEN="$(kubectl -n ci get secret sonarqube -o jsonpath='{.data.token}' | base64 -d)"
cd ~/work/training-pfe-loan-notification-service
make sonar    # まず、いまのコードを解析する(基準になる)
```

次の内容で、`internal/mail/same.go` を作ります。

```go
package mail

// Same は、常に true になる比較をしている。
func Same(a int) bool {
	return a == a
}
```

```bash
make sonar
```

`QUALITY GATE STATUS: FAILED` と出て、`make` が失敗します。画面では **New Code** に、いま足したコードの問題が出ています。確かめたら、ファイルを消して、もう一度 `make sonar` を実行します。今度は合格します。

## 5. 考えてみる

- Quality Gate を厳しくすると、コードの品質は上がるでしょうか。数字を満たすためだけの書き換えが増えないようにするには、どうすればよいでしょうか。
- 4 つのサービスは、同じ設定(`sonar-project.properties`)と同じターゲットを持っています。新しいサービスを作るときに、これを毎回手で書かずに済ませるには、どこに置くとよいでしょうか(Ch6、追加1 を思い出してください)。

## 元に戻す

```bash
make undeploy-sonarqube    # 解析の結果も消える
```

## うまくいかないとき

| 症状 | 確認すること |
|---|---|
| SonarQube の Pod が再起動を繰り返す | `kubectl -n sonarqube describe pod` に `OOMKilled` があれば、メモリ不足。ほかの部品を止める |
| `make sonarqube` が `SonarQube の準備ができません` で終わる | 最初の起動に時間がかかっている。`kubectl -n sonarqube logs deployment/sonarqube --tail=20` に `SonarQube is operational` が出てから、もう一度 `make sonarqube` を実行する |
| `make sonar` が `Not authorized` や `401` で失敗する | トークンが古い(SonarQube を入れ直したときなど)。`make sonarqube` をもう一度実行すると、作り直す |
| Tekton で `SONAR_HOST_URL と SONAR_TOKEN を環境変数で指定してください` と出る | Secret `ci/sonarqube` が無い。`make sonarqube` を実行する |
| Tekton で `No rule to make target 'sonar'` と出る | サービスのリポジトリの `REVISION` が古い。`main` を指定する |

## 補足

- Community Build が解析できるのは `main` だけです(ブランチと PR の解析は有償版の機能)。そのため、GitHub Actions でも `main` への push のときだけ動かします。
- GitHub Actions から届く SonarQube があるときは、サービスのリポジトリに、変数 `SONAR_HOST_URL` とシークレット `SONAR_TOKEN` を登録します。CI の設定は、変数があれば `make sonar` を呼ぶようになっています。
- テストのカバレッジは取り込んでいません(基準の計算からも外しています)。取り込むときは、JaCoCo などのレポートを作り、`sonar-project.properties` にその場所を書きます。
- 勉強会では、データの保存に組み込みのデータベース(H2)を使っています。更新のときにデータを引き継げないので、会社で使うときは PostgreSQL にします。
