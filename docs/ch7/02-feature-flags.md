# Ch7-2. 機能フラグで、アプリの動きを環境ごとに変える

機能フラグ(feature flag)は、アプリを作り直さずに、機能を入れたり止めたりする仕組みです。新しい機能をコードに入れたまま止めておき、dev で試してから staging、production の順に有効にする、といった使い方をします。

与信審査アプリは、機能フラグを [OpenFeature](https://openfeature.dev/) の API で読みます。OpenFeature は、フラグの読み方だけを決めた、ベンダーに依存しない API です。フラグの値を返すサービス(provider)は差し替えられます。この勉強会では、OpenFeature の [flagd](https://flagd.dev/) を、環境ごとに 1 つ動かします。

```
環境リポジトリ(envs/dev/values.yaml)
  featureFlags.flags.debugEnabled.defaultVariant: enabled
        │ Argo CD
        ▼
ConfigMap loan-flagd(flags.json) ──▶ flagd(loan-flagd:8013) ──▶ portal、application、notification
                                     ファイルの変更を監視して、        (OpenFeature の SDK と flagd の provider。
                                     つながっているアプリに知らせる      変更を知らされて、次の評価から新しい値を使う)
```

## フラグ

| フラグ | 既定 | 使うサービス | `disabled` / `enabled` にすると |
|---|---|---|---|
| `applicationsOpen` | `enabled` | portal、application | `disabled`: 申込(Hello World ではイベントの送信)を受け付けない。portal はフォームを出さず、application の API は 503 を返す |
| `debugEnabled` | `disabled` | portal | `enabled`: portal の画面に「デバッグ」の欄(フラグの値、バックエンドの応答)を出す |
| `notificationsEnabled` | `enabled` | notification | `disabled`: 通知のメールを送らない(受け取ったことだけをログに出す) |

フラグの定義は、chart の `values.yaml` の `featureFlags.flags` にあります。環境ごとに変えるときは、環境リポジトリの values で `defaultVariant` だけを上書きします。

> **flagd に接続できないとき**: アプリは、コードに書いた既定値(上の表の「既定」)で動きます。flagd が止まっていても、アプリは止まりません。

## 前提

- Ch7-1 の前提と同じ(アプリと chart が Ch7 のバージョン)。Dapr を使っていても、使っていなくても進められます。
- chart は、既定で flagd を入れます(`featureFlags.enabled: true`)。

```bash
kubectl -n loan-screening-dev get deploy loan-flagd
kubectl -n loan-screening-dev get configmap loan-flagd -o jsonpath='{.data.flags\.json}'
```

## 1. デバッグの表示を dev だけで有効にする

環境リポジトリで、`envs/dev/values.yaml` に次を足します。

```yaml
featureFlags:
  flags:
    debugEnabled:
      defaultVariant: enabled
```

Helm は values を深くマージするので、`state` と `variants` は chart の値のまま、`defaultVariant` だけが変わります。PR を出して、マージします。

```bash
git switch -c feature/dev-debug
git commit -am "feat: dev でデバッグの表示を有効にする"
git push -u origin feature/dev-debug
gh pr create --fill
gh pr merge --squash --delete-branch
```

http://dev.localhost:8080/ を開き直します。**2〜3 分**で、画面の下に「デバッグ」の欄が出ます。時間がかかるのは、Argo CD が Git の変更に気づくまで(約 1 分)と、kubelet が ConfigMap の変更を Pod のファイルに反映するまで(約 1 分)を待つためです。

Pod は作り直されていません。flagd がファイルの変更に気づいて、新しい値を返しています。

```bash
kubectl -n loan-screening-dev get pods                 # AGE が変わっていない
kubectl -n loan-screening-dev logs deploy/loan-flagd   # flags.json の変更を検知したログ
```

```
info	file/filepath_sync.go:124	filepath event: /etc/flagd/flags.json CHMOD	{"component": "sync", "sync": "fsnotify"}
info	file/filepath_sync.go:124	filepath event: /etc/flagd/flags.json REMOVE	{"component": "sync", "sync": "fsnotify"}
```

staging と production は、PR を出していないので、デバッグの欄は出ません。

## 2. 申込の受付を止める

`applicationsOpen` を `disabled` にする PR を出します(1 の `debugEnabled` と並べて書きます)。

```yaml
featureFlags:
  flags:
    debugEnabled:
      defaultVariant: enabled
    applicationsOpen:
      defaultVariant: disabled
```

反映されると、portal の画面は、フォームの代わりに「受付を停止しています。」と表示します。画面を通さずに application の API を呼んでも、受け付けません。

```bash
kubectl -n loan-screening-dev run curl --rm -i --restart=Never --image=curlimages/curl -- \
  curl -s -o /dev/null -w '%{http_code}\n' -X POST -H 'Content-Type: application/json' \
  -d '{"message":"test"}' http://loan-application-service/hello/events
```

```
503
```

画面でフォームを隠すだけでは、古い画面を開いたままの人や、API を直接呼ぶ人を止められません。そのため、portal と application の両方が同じフラグを見ています。

## 3. 通知のメールを止める

`notificationsEnabled` を `disabled` にする PR を出し、反映されてからイベントを送ります(2 で止めた受付は、先に `enabled` に戻します)。メールは届かず(http://dev.localhost:8080/mailpit/)、notification のログに次のように出ます。

```bash
kubectl -n loan-screening-dev logs deploy/loan-notification-service -c app --tail=3
```

```
{"level":"INFO","msg":"notification skipped (feature flag notificationsEnabled is off)","id":"eabcde24-1c23-4346-8ba9-6a31bcdf1a04"}
```

> Dapr を使っていないときは、`-c app` を付けなくても構いません(コンテナが 1 つのため)。

## 4. ConfigMap を直接変えてみる

フラグも、環境の一部として Argo CD が管理しています。ConfigMap を直接書き換えても、Ch4-3 と同じく、Argo CD が Git の内容に戻します。

```bash
kubectl -n loan-screening-dev edit configmap loan-flagd   # 値を変えて保存する
kubectl -n loan-screening-dev get configmap loan-flagd -o jsonpath='{.data.flags\.json}'   # 数秒で元に戻る
```

フラグを「誰が、いつ、なぜ変えたか」は、環境リポジトリの PR に残ります。急いで止めたいときも、PR で変えます(revert で戻せます)。

## 5. 元に戻す

1〜3 の PR を revert します。

## 補足

- **アプリのコード**: フラグを読むコードは、各サービスの `FeatureFlags.java`(application)、`src/lib/flags.ts`(portal)、`internal/feature/feature.go`(notification)にあります。環境変数 `FLAGD_HOST` があるときだけ flagd の provider を使い、無いときはコードの既定値で動きます。テストでは、メモリの中でフラグを返す provider を使っています。
- **手元の開発環境**: 各サービスの `compose.yaml` にも flagd が入っています。フラグの定義は、リポジトリの `dev/flags/flags.json` です。ファイルを変えると、flagd が変更を検知して、`make run` で動かしているアプリに反映されます。反映されないとき(ファイルの変更が、コンテナに通知されない環境)は、`docker compose restart flagd` を実行します。
- **条件付きのフラグ**: flagd は、利用者や地域などの条件で値を変える `targeting` も書けます(https://flagd.dev/reference/flag-definitions/)。chart の `featureFlags.flags` は flagd の定義をそのまま書くので、`targeting` も書けます。ただし、条件に使う情報(利用者の ID など)は、アプリがフラグを読むときに渡す必要があります。今のアプリは渡していません。
- **フラグの後片付け**: 機能を全環境で有効にして安定したら、フラグとフラグで分けたコードを消します。フラグを残し続けると、コードの分岐が増えて読みにくくなります。
