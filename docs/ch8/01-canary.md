# Ch8-1. 新しいバージョンを、少しずつ出す(カナリアリリース)

Ch4 では、CI がイメージを作り、環境リポジトリの PR をマージすると、Argo CD がクラスターに反映するようにしました。ただし、反映した瞬間に、**全員が新しいバージョンを使う**ことになります。問題があれば、全員に影響します。

Ch8 では、**デプロイ(クラスターに入れること)とリリース(利用者に使ってもらうこと)を分けます**。新しいバージョンをクラスターに入れても、すぐには全員に出さず、確かめながら広げます。

| 節 | 方法 | 内容 |
|---|---|---|
| Ch8-1(この節) | カナリアリリース(Argo Rollouts) | 確認する人だけ → 20% → 50% → 全員、と少しずつ広げる |
| [Ch8-2](02-blue-green.md) | Blue/Green(Argo Rollouts) | 新旧を並べて動かし、確かめてから一度に切り替える |
| [Ch8-3](03-knative.md) | Knative Serving | リビジョンとトラフィックの割合で出し分け、使われないときは Pod を 0 台にする |

## 仕組み

```
環境リポジトリ(イメージのタグを変える PR)
   │ Argo CD
   ▼
Rollout loan-portal-service ◀── Argo Rollouts のコントローラー
   ├─ 前のバージョンの Pod ◀── Service loan-portal-service         ◀─ 80% ─┐
   └─ 新しいバージョンの Pod ◀── Service loan-portal-service-canary ◀─ 20% ─┤ HTTPRoute の weight
                                                                          │
                                                        Gateway(shared)──┘
```

- **Rollout**: Argo Rollouts のリソースです。Deployment と同じように Pod を作りますが、新しいバージョンをどう出すか(`strategy`)を細かく書けます。
- **振り分け**: 割合は、Gateway(Ch2-2)の HTTPRoute の `weight` で決まります。Argo Rollouts の Gateway API の plugin が、段階に合わせて書き換えます。Pod が 1 つずつしかなくても、20% を正しく送れます。
- **自動の判定**: AnalysisTemplate に書いた確認を、新しいバージョンの Pod に対して行います。失敗したら、自動で中止して前のバージョンに戻します。

対象は portal だけです。入口の Gateway で振り分けられるのは、ブラウザから直接呼ばれる portal だけだからです(ほかのサービスについては、最後の「補足」を参照)。

## 前提

- Ch4 の状態(dev 環境が Argo CD で動いていて、環境リポジトリの PR で変えられる)。Ch7 の Dapr は、使っていても使っていなくても構いません。
- portal と chart が、Ch8 の機能が入ったバージョンになっていること。`http://dev.localhost:8080/` に「バージョン: sha-xxxxxxx」と出ていれば、portal は新しいバージョンです。

```bash
curl -s http://dev.localhost:8080/api/hello
```

```
{"service":"loan-portal-service","message":"Hello, World","version":"sha-xxxxxxx"}
```

このバージョンは、イメージに埋め込んだものではなく、chart が環境変数 `APP_VERSION` で渡したタグです。リリースのときはイメージを作り直さずにタグだけを足す(Ch4-4)ので、埋め込むと、タグと表示が合わなくなるためです。

## 1. Argo Rollouts を入れる

`training-pfe-workshop` の Dev Container で実行します。`kubectl` の plugin(`kubectl argo rollouts`)も使うので、`git pull` の後に **Dev Containers: Rebuild Container** で作り直してください。

```bash
git pull
make rollouts        # 1 分ほどかかる
kubectl argo rollouts version
```

platform-gitops の ApplicationSet には、次の設定が入っています。カナリアの間はコントローラーが HTTPRoute を書き換えるので、何もしないと、Argo CD が「Git と違う」と判断して元に戻してしまうためです。

| 設定 | 内容 |
|---|---|
| `ignoreDifferences` | HTTPRoute の `weight` と、確認用のヘッダーのルールの違いを無視する |
| `ApplyOutOfSyncOnly=true` | Git と違いのあるリソースだけを apply する。カナリアの途中で別の値(フラグなど)を変えても、HTTPRoute の割合は戻らない |

## 2. dev の portal を Rollout にする

環境リポジトリ(`training-pfe-loan-screening-environments`)で、`envs/dev/values.yaml` に次の 2 行を足します。

```yaml
rollout:
  enabled: true
```

PR を出して、マージします。

```bash
git switch -c feature/dev-rollout
git commit -am "feat: dev の portal をカナリアリリースにする"
git push -u origin feature/dev-rollout
gh pr create --fill
gh pr merge --squash --delete-branch
```

1〜2 分で、portal が Deployment から Rollout に替わります。Argo CD は、Rollout の Pod の準備ができてから Deployment を消すので、切り替えの間も画面は使えます。

```bash
kubectl argo rollouts get rollout loan-portal-service -n loan-screening-dev
```

```
Name:            loan-portal-service
Namespace:       loan-screening-dev
Status:          ✔ Healthy
Strategy:        Canary
  Step:          9/9
  SetWeight:     100
  ActualWeight:  100
(略)
```

## 3. 新しいバージョンを出す

`training-pfe-loan-portal-service` で、画面に見える変更を 1 つ入れます。例えば、`src/components/Greeting.tsx` の見出しの下に 1 行足します。PR を出してマージすると、CI がイメージを作り、dev のタグを書き換えます(Ch4-4)。

Argo CD が反映すると、カナリアが始まります。別のターミナルで見ておきます。

```bash
kubectl argo rollouts get rollout loan-portal-service -n loan-screening-dev --watch
```

30 秒ほどで、`Paused` になって止まります。

```
Status:          ॥ Paused
Message:         CanaryPauseStep
Strategy:        Canary
  Step:          3/9
  SetWeight:     0
  ActualWeight:  0
Images:          docker.io/<名前空間>/loan-portal-service:sha-aaaaaaa (stable)
                 docker.io/<名前空間>/loan-portal-service:sha-bbbbbbb (canary)
(略)
├──# revision:2
│  ├──⧉ loan-portal-service-7bdcd74f6b           ReplicaSet   ✔ Healthy     31s    canary
│  │  └──□ loan-portal-service-7bdcd74f6b-fd6jj  Pod          ✔ Running     30s    ready:1/1
│  └──α loan-portal-service-7bdcd74f6b-2-2       AnalysisRun  ✔ Successful  26s    ✔ 3
└──# revision:1
   └──⧉ loan-portal-service-c6c74cb8b            ReplicaSet   ✔ Healthy     2m10s  stable
```

新しいバージョンの Pod は動いていて、自動の判定(AnalysisRun)も 3 回とも成功しています。しかし、利用者には**まだ一度も出ていません**。Argo CD の画面では、Application は `Synced`(Git と同じ)で、状態は `Suspended`(人の判断を待っている)です。

段階は、chart の `values.yaml` の `rollout.canary.steps` に書いてあります。

| 段階 | 利用者への割合 | 内容 |
|---|---|---|
| 1 | 0% | 新しいバージョンの Pod を作り、ヘッダー `x-canary: true` を付けたリクエストだけを送る |
| 2 | 0% | 自動の判定。新しい Pod から、3 つのバックエンドに接続できるかを 10 秒おきに 3 回調べる |
| 3 | 0% | **人が先に進めるまで待つ**(いまここ) |
| 4 | 20% | 2 分待つ |
| 5 | 50% | 2 分待つ |
| 6 | 100% | 前のバージョンの Pod を消す |

## 4. 利用者より先に、新しいバージョンを使ってみる

`make traffic` は、portal に 100 回リクエストを送り、どのバージョンが応答したかを数えます。

```bash
make traffic BASE_URL=http://dev.localhost:8080
make traffic BASE_URL=http://dev.localhost:8080 COUNT=20 HEADER="x-canary: true"
```

```
    100 sha-aaaaaaa
```

```
     20 sha-bbbbbbb
```

ヘッダーを付けたときだけ、新しいバージョンに届きます。コントローラーが、HTTPRoute に 3 つめのルール(`loan-portal-canary-header`)を足しているためです。

```bash
kubectl -n loan-screening-dev get httproute loan-screening-application -o yaml
```

ブラウザで見るときは、リクエストにヘッダーを足す拡張機能(ModHeader など)で `x-canary: true` を付けます。PC に拡張機能を入れられないときは、Ch8-2 の方法(別のホスト名)を使ってください。

## 5. 少しずつ広げる

問題が無ければ、先に進めます(promote)。Argo CD の画面で Rollout `loan-portal-service` のメニュー(**⋮**)から **Resume** を選んでも同じです。

```bash
kubectl argo rollouts promote loan-portal-service -n loan-screening-dev
make traffic BASE_URL=http://dev.localhost:8080
```

```
     78 sha-aaaaaaa
     22 sha-bbbbbbb
```

約 20% が新しいバージョンになりました。ブラウザで再読み込みを繰り返すと、ときどき新しい画面が出ます。2 分後に 50%、さらに 2 分後に 100% になります。待たずに次に進めるときは、もう一度 `promote` を実行します。

最後まで進むと、`Status` が `Healthy` になります。

## 6. 問題のあるバージョンは、自動で止まる

設定を間違えたまま出すとどうなるかを見ます。環境リポジトリの `envs/dev/values.yaml` で、portal のバックエンドの URL をわざと間違えます(`service` → `servise`)。

```yaml
services:
  portal:
    tag: sha-bbbbbbb          # この行は変えない
    backendUrls:
      status: http://loan-status-servise
```

PR を出してマージすると、設定が変わったので、カナリアが始まります(イメージのタグが同じでも、Pod の設定が変われば新しいバージョンとして扱われます)。今度は、自動の判定で失敗します。

```bash
kubectl argo rollouts get rollout loan-portal-service -n loan-screening-dev
```

```
Status:          ✖ Degraded
Message:         RolloutAborted: Rollout aborted update to revision 3: Step-based analysis phase error/failed: Metric "backends" assessed Failed due to failed (1) > failureLimit (0)
```

新しい Pod そのものは `Running` で、ヘルスチェックも通っています。それでも、バックエンドにつながらないことを判定が見つけて、利用者に出る前に中止しました。画面を開いて、前のバージョンがそのまま動いていることを確かめてください。

```bash
make traffic BASE_URL=http://dev.localhost:8080 COUNT=20
make smoke BASE_URL=http://dev.localhost:8080
```

### Git も元に戻す

クラスターは前のバージョンに戻りましたが、**Git には間違った設定が残っています**。Argo CD の Application も `Degraded` のままです。PR を revert してください。動いているバージョンと同じ内容に戻るので、段階を踏まずに、数秒で `Healthy` になります。

> 利用者を守るのは Argo Rollouts(すぐに止める)、正しい状態を残すのは Git(revert する)、という分担です。

### 途中で、人が止めるとき

確認の途中で問題に気づいたときは、`abort` で止めます。全員がすぐに前のバージョンに戻ります。その後、Git を revert します。

```bash
kubectl argo rollouts abort loan-portal-service -n loan-screening-dev
```

一時的な障害で失敗したときは、`kubectl argo rollouts retry rollout loan-portal-service -n loan-screening-dev` で、最初の段階からやり直せます。

## 自動の判定の中身

判定は、AnalysisTemplate `loan-portal-backends`(chart の `templates/rollout.yaml`)に書いてあります。新しいバージョンの Pod の `GET /api/backends` を呼び、`ok` が `true` なら成功です。

```bash
curl -s http://dev.localhost:8080/api/backends
```

```
{"ok":true,"backends":{"loan-application-service":true,"loan-status-service":true,"loan-notification-service":true}}
```

実際のリリースでは、エラーの割合や応答時間といった、利用者が受けている影響で判定するのが普通です。それには監視の仕組み(Prometheus)が要ります。Ch9 で用意します。

## うまくいかないとき

| 症状 | 原因 | 対処 |
|---|---|---|
| Argo CD の同期が、`Rollout`(`argoproj.io`)の CRD が見つからないというエラーで失敗する | Argo Rollouts を入れていない | `make rollouts` を実行してから、Argo CD の画面で **SYNC** を押す |
| 判定が `Error` になる | portal のイメージが Ch8 より前で、`/api/backends` が無い | portal のタグを新しいものにする |
| カナリアが始まらず、すぐに `Healthy` になる | 前に動いていたバージョンと同じ内容に戻した | 正しい動作(戻すときは段階を踏まない) |
| `make traffic` の割合が 20% からずれる | リクエストごとに確率で振り分けるため | `COUNT=500` などで増やすと、20% に近づく |
| 割合がすぐに 0% に戻る | Argo CD が HTTPRoute を戻している | Application の `ignoreDifferences` と `ApplyOutOfSyncOnly` を確かめる。無ければ platform-gitops が古い |

## 補足

- **画面のあるアプリと割合**: 割合はリクエストごとに決まるので、同じ人に、新旧の画面が交互に出ることがあります。画面の見た目が大きく変わるときは、ヘッダーで対象の人を決めるか、Blue/Green(Ch8-2)か、機能フラグ(Ch7-2)を使います。
- **ほかのサービスを対象にしない理由**: status と notification は、Kafka からイベントを受け取ります。同じ consumer group の Pod の間でイベントを分け合うので、HTTP の割合では制御できません。カナリアの Pod を起動した時点で、イベントの一部を処理し始めます。application は HTTP で呼ばれますが、呼ぶのはクラスターの中の portal で、Gateway を通りません。振り分けるには、メッシュの中で HTTP を扱うプロキシ(Istio の waypoint)が要ります。
- **データベースの変更**: カナリアの間は、新旧のバージョンが同じデータベースを使います。表の変更は、古いバージョンが動いたままでも困らない形(列を足す → 両方が使う → 古い列を消す)に分けて行います。
- **Rollout から Deployment に戻すとき**: `rollout.enabled` を消すと Deployment に戻りますが、切り替えのときに数秒だけ 503 になることがあります(手元の確認では約 2 秒)。Deployment から Rollout にするときは途切れません。
- **画面**: 手元だけで使う Argo Rollouts の画面は、`kubectl argo rollouts dashboard -n loan-screening-dev` で開けます(http://localhost:3100/)。認証が無いので、クラスターには入れていません。

Ch8-2 に進むときは、`rollout.enabled: true` を残しておいてください。
