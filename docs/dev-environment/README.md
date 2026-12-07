# 開発環境ガイド

与信審査アプリ(`training-pfe-loan-*`)とプラットフォームのサービスを開発するための、標準の開発環境の作り方と使い方をまとめたガイドです。

## 標準の構成

手元の Windows 11 の PC には VS Code だけを入れます。ビルドやテスト、コンテナの実行は、すべて RHEL 10 のサーバー上の **Dev Container** の中で行います。

```
Windows 11 の PC                         RHEL 10 のサーバー(開発者ごとに 1 台)
┌───────────────────┐    SSH    ┌───────────────────────────────────────────────┐
│ VS Code            │──────────▶│ VS Code Server                                 │
│  ・Remote - SSH    │           │ Docker Engine                                  │
│  ・Dev Containers  │           │  ├─ Dev Container(JDK / Go / Node、各種 CLI) │
│ ブラウザ           │◀─ポート転送─│  │     docker.sock を共有、ホストのネットワーク  │
└───────────────────┘           │  ├─ 依存サービス(PostgreSQL / Valkey / Kafka) │
                                 │  ├─ Testcontainers が起動するコンテナ          │
                                 │  └─ KinD クラスター                             │
                                 └───────────────────────────────────────────────┘
```

この構成にしている理由:

- **PC の制限を受けにくい。** 必要なのは VS Code と SSH だけです。VS Code はユーザー単位のインストーラーなら管理者権限なしで入れられ、SSH クライアントは Windows 11 に標準で入っています。
- **全員が同じツールのバージョンで開発できる。** JDK、Go、Node.js、各種 CLI のバージョンは、各リポジトリの `.devcontainer/devcontainer.json` で固定しています。
- **CI と同じ手順で動く。** ビルドやテストの入口は各リポジトリの `Makefile` にまとめてあり、GitHub Actions と Tekton も同じ `make` のターゲットを呼びます。
- **Kubernetes にすぐ載せられる。** 同じサーバーで KinD が動いているので、Dev Container からそのままデプロイして確認できます。

同じ `devcontainer.json` は、手元の PC の Docker Desktop、Rancher Desktop、Podman Desktop でも使えます。ただし、このガイドが手順を示しているのは RHEL のサーバーで動かす構成だけです。

## 対象のリポジトリ

| リポジトリ | 言語 | アプリのポート | 依存するサービス(予定) |
|---|---|---|---|
| `training-pfe-loan-application-service` | Java / Spring Boot(Maven) | 8081 | PostgreSQL、Kafka(送信)、WireMock(信用情報機関の模擬) |
| `training-pfe-loan-status-service` | Java / Quarkus(Maven) | 8082 | Valkey、Kafka(受信) |
| `training-pfe-loan-notification-service` | Go | 8083 | Kafka(受信)、Mailpit(メール送信の模擬) |
| `training-pfe-loan-portal-service` | Next.js(Node.js) | 3000 | 上の 3 サービスの API(開発中は WireMock の模擬で代用) |
| `training-pfe-bespoke-dev-portal-service` | Go | 8084 | Kubernetes API(KinD と Crossplane) |
| `training-pfe-dora-metrics-service` | Go | 8085 | CloudEvents(HTTP)の受信。保存先は未定 |

- ポートは、複数のサービスを同時に起動してもぶつからないように、サービスごとに割り当てています(4章を参照)。
- 依存するサービスは、アプリの実装に合わせてこの表を更新します。

## ガイドの構成

| 章 | 内容 | 主な読み手 |
|---|---|---|
| [1. Windows 11 の PC の準備](01-windows-client.md) | VS Code と拡張機能、SSH の鍵と接続の設定 | 開発者全員 |
| [2. RHEL 10 のサーバーの準備](02-rhel-server.md) | Docker Engine、カーネルパラメーター、Git と GitHub の認証 | サーバーを用意する人。勉強会では講師が済ませておく部分がある |
| [3. クローン、ビルド、単体テスト](03-clone-build-test.md) | リポジトリのクローン、Dev Container の起動、`make` のターゲット | 開発者全員 |
| [4. データサービスを使った動作確認](04-data-services.md) | PostgreSQL / Valkey / Kafka を使った API の確認の方針と手順 | 開発者全員 |

## 各リポジトリにある開発用のファイル

| ファイル | 内容 |
|---|---|
| `.devcontainer/devcontainer.json` | Dev Container の定義(言語のツール、CLI、VS Code の拡張機能) |
| `.devcontainer/post-create.sh` | Dev Container を作ったときに 1 回だけ実行する処理(kind のインストール、キャッシュの volume の所有者の修正、`gh auth setup-git`) |
| `Makefile` | ビルド、テスト、起動などの共通の入口。`make help` で一覧を表示する |
| `compose.yaml` | ローカルで動作確認するための依存サービス(依存サービスがあるリポジトリだけ) |
| `api/` | OpenAPI の定義と、動作確認用の `.http` ファイル |
| `dev/` | 動作確認用のデータ(Kafka に送るサンプルのイベント、WireMock のスタブ) |
| `.gitattributes` | 改行コードを LF にそろえる設定 |

リポジトリ固有の手順(起動の確認、期待する応答、設定の環境変数)は、各リポジトリの README に書いています。

## バージョン

ツールやイメージのバージョンは、このリポジトリの `versions.env` で一元管理します。このガイドに書いてあるバージョンは例です。実際の値は `versions.env` と各リポジトリの設定ファイルを正とします。
