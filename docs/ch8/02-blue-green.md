# Ch8-2. 新旧を並べて、一度に切り替える(Blue/Green)

カナリアは、新旧のバージョンが同時に利用者に出ます。新旧が混ざると困る変更(画面の作りが大きく変わるなど)では、**Blue/Green** を使います。新しいバージョンを、利用者から見えないところで本番と同じ設定で動かし、確かめてから、全員を一度に切り替えます。

```
http://dev.localhost:8080/          ──▶ Service loan-portal-service(active)          ──▶ 前のバージョン(Blue)
http://preview-dev.localhost:8080/  ──▶ Service loan-portal-service-preview(preview) ──▶ 新しいバージョン(Green)

promote すると、active の Service が新しいバージョンを指す
```

## 前提

- Ch8-1 を終えて、dev の portal が Rollout で動いていること。カナリアの途中ではないこと(`Status` が `Healthy`)。

## 1. 方法を Blue/Green に変える

環境リポジトリの `envs/dev/values.yaml` で、`rollout` を次のように変え、PR を出してマージします。

```yaml
rollout:
  enabled: true
  strategy: blueGreen
  blueGreen:
    previewHostnames:
      - preview-dev.localhost
```

方法を変えただけなので、新しいバージョンは作られません。切り替える前のバージョンを開く入口(HTTPRoute `loan-screening-application-preview`)が増えます。いまは、どちらの URL でも同じバージョンが出ます。

```bash
kubectl -n loan-screening-dev get httproute
```

## 2. 新しいバージョンを、先に見る

Ch8-1 と同じように、portal に変更を 1 つ入れて PR をマージします。30 秒ほどで、`Paused` になります。

```bash
kubectl argo rollouts get rollout loan-portal-service -n loan-screening-dev
```

```
Status:          ॥ Paused
Message:         BlueGreenPause
Strategy:        BlueGreen
Images:          docker.io/<名前空間>/loan-portal-service:sha-bbbbbbb (stable, active)
                 docker.io/<名前空間>/loan-portal-service:sha-ccccccc (preview)
(略)
│  └──α loan-portal-service-7bdcd74f6b-6-pre     AnalysisRun  ✔ Successful  27s    ✔ 3
```

自動の判定(カナリアと同じ AnalysisTemplate)は、切り替えの前に済んでいます(`prePromotionAnalysis`)。2 つの URL をブラウザで開いて、見比べてください。ヘッダーを付ける拡張機能は要りません。

```bash
make traffic BASE_URL=http://dev.localhost:8080 COUNT=10
make traffic BASE_URL=http://preview-dev.localhost:8080 COUNT=10
```

```
     10 sha-bbbbbbb
```

```
     10 sha-ccccccc
```

preview の portal も、dev の環境の本物のバックエンドにつながっています。preview の画面からイベントを送ると、dev のデータに入ります。

## 3. 切り替える

```bash
kubectl argo rollouts promote loan-portal-service -n loan-screening-dev
make traffic BASE_URL=http://dev.localhost:8080 COUNT=10
```

```
     10 sha-ccccccc
```

全員が、一度に新しいバージョンになりました。前のバージョンの Pod は、5 分間(`scaleDownDelaySeconds: 300`)残ります。この間に問題が見つかったときは、環境リポジトリの PR を revert します。前の Pod がまだ動いているので、判定も `promote` も挟まずに、Argo CD が反映した時点ですぐに戻ります。5 分を過ぎてから戻すときは、新しいバージョンを出すときと同じ手順(判定 → `promote`)になります。

切り替える前にやめるときは、`kubectl argo rollouts abort loan-portal-service -n loan-screening-dev` を実行し、Git を revert します。

## カナリアと Blue/Green の比べ方

| | カナリア | Blue/Green |
|---|---|---|
| 新旧が同時に利用者に出るか | 出る(割合を決めて) | 出ない |
| 問題があったときの影響 | 一部の人だけ | 切り替えた後は全員 |
| 問題を見つける手がかり | 実際の利用者のリクエスト | 切り替える前の確認(人と自動の判定) |
| 必要な Pod の数 | 割合に合わせて少しずつ増やせる | 切り替えの間は 2 倍 |
| 向いている変更 | 性能や不具合を、実際の負荷で確かめたいもの | 新旧が混ざると困るもの、一度に切り替えたいもの |

## 元に戻す

Ch8-3 に進む前に、環境リポジトリの `envs/dev/values.yaml` から `rollout` を消す PR を出して、Deployment に戻します(そのまま続けることもできます)。

## うまくいかないとき

| 症状 | 原因 | 対処 |
|---|---|---|
| `preview-dev.localhost` が 404 になる | `previewHostnames` を書いていないか、Argo CD がまだ反映していない | `kubectl -n loan-screening-dev get httproute` に `loan-screening-application-preview` があるかを見る |
| 新しいバージョンが出ないまま `Degraded` になる | 自動の判定に失敗した | `kubectl -n loan-screening-dev get analysisrun` と、`kubectl argo rollouts get rollout` の `Message` を見る |
