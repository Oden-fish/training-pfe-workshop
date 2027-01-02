# training-pfe-workshop

Platform Engineering 勉強会(与信審査版)の手順書・環境構築スクリプト・バージョン一覧

| 場所 | 内容 |
|---|---|
| [`docs/dev-environment/`](docs/dev-environment/README.md) | 開発環境ガイド(PC、RHEL のサーバー、Dev Container) |
| `docs/ch2/` | Ch2: クラスターの作成とアプリのデプロイ。[1. KinD のクラスターを作る](docs/ch2/01-cluster.md)、[2. Gateway を用意する](docs/ch2/02-gateway.md)、[3. データサービスのオペレーターを入れる](docs/ch2/03-data-operators.md)、[4. アプリをデプロイする](docs/ch2/04-deploy-app.md) |
| `docs/ch3/` | Ch3: CI。[1. GitHub Actions](docs/ch3/01-github-actions.md)、[2. Tekton](docs/ch3/02-tekton.md) |
| `docs/ch4/` | Ch4: GitOps。[1. Argo CD を入れる](docs/ch4/01-argocd.md)、[2. 環境を Git から作る](docs/ch4/02-environments.md)、[3. 環境を PR で変える](docs/ch4/03-change-by-pr.md)、[4. リリースと環境の昇格](docs/ch4/04-release-flow.md) |
| `docs/ch5/` | Ch5: プラットフォームの API(Crossplane)。[1. Crossplane とプラットフォームの API を入れる](docs/ch5/01-crossplane.md)、[2. API を使って DB と Kafka を作ってみる](docs/ch5/02-try-xr.md)、[3. 環境のデータサービスを API に切り替える](docs/ch5/03-environments.md)、[4. プラットフォームの API を変更して、リリースする](docs/ch5/04-platform-api-release.md)、[5. クラウドの Composition を読む](docs/ch5/05-cloud-compositions.md) |
| `docs/ch6/` | Ch6: 開発環境の払い出し(vCluster)。[1. 自分用の開発環境を API で作る](docs/ch6/01-dev-environments.md)、[2. 開発者ポータルの画面から、開発環境を作る](docs/ch6/02-dev-portal.md) |
| `docs/ch7/` | Ch7: アプリの実行基盤(Dapr、OpenFeature)。[1. Dapr で、アプリから Kafka と Valkey の接続を外す](docs/ch7/01-dapr.md)、[2. 機能フラグで、アプリの動きを環境ごとに変える](docs/ch7/02-feature-flags.md) |
| `docs/ch8/` | Ch8: リリース戦略。[1. 新しいバージョンを、少しずつ出す(カナリアリリース)](docs/ch8/01-canary.md)、[2. 新旧を並べて、一度に切り替える(Blue/Green)](docs/ch8/02-blue-green.md)、[3. リビジョンと割合で出し分ける(Knative Serving)](docs/ch8/03-knative.md) |
| `docs/ch9/` | Ch9: 観測と DORA メトリクス。[1. アプリの中で起きていることを見る(トレースとメトリクス)](docs/ch9/01-observability.md)、[2. 開発の速さを測る(DORA メトリクス)](docs/ch9/02-dora.md)、[3. CI と CD のイベントを、1 か所に集めて配る(CloudEvents、Knative Eventing)](docs/ch9/03-cloudevents.md) |
| `docs/extra/` | 追加の題材。[1. Backstage で、カタログとテンプレートを用意する](docs/extra/01-backstage.md)、[2. Kyverno で、環境に入れてよいものを決める](docs/extra/02-kyverno.md)、[3. CI で作ったイメージだけを動かす(脆弱性の検査、署名、SBOM)](docs/extra/03-supply-chain.md)、[4. SonarQube で、コードの品質を調べる](docs/extra/04-sonarqube.md) |
| `cluster/`、`Makefile` | クラスターの設定と、作成・インストール・アプリのデプロイ用のターゲット(`make help`) |
| `scripts/setup-ci.sh` | GitHub Actions の push 先の登録(イメージ、chart、Crossplane のパッケージ)。環境リポジトリには、イメージの取得元だけを登録する |
| `scripts/setup-promote.sh` | GitHub Actions が環境リポジトリに PR を出すためのトークンの登録(Ch4-4) |
| `scripts/smoke.sh` | デプロイしたアプリの通しの確認(`make smoke`) |
| `scripts/traffic.sh` | ポータルの、どのバージョンが応答したかを数える(`make traffic`。Ch8) |
| `versions.env` | ツール、プラットフォームの部品、イメージ、アプリの chart のバージョン |
