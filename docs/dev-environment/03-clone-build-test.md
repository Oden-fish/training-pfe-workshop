# 3. クローン、ビルド、単体テスト

この章の操作は、すべて VS Code から `pfe-dev` に接続した状態で行います(1.6 を参照)。

## 3.1 作業ディレクトリと Owner の設定

リポジトリはサーバーの `~/work` の下にクローンします。

```bash
mkdir -p ~/work ~/.kube
```

`~/.kube` は、Dev Container に KinD の接続情報を渡すために使います。各リポジトリの `devcontainer.json` も起動の前に作りますが(`initializeCommand`)、ここで作っておけば確実です。無いままマウントすると、Docker が root 権限で作ってしまい、書き込めなくなります。

リポジトリの Owner(GitHub のユーザーまたは Organization)は、勉強会ごとに変わります。講師から案内された値を設定します。

```bash
echo 'export GH_OWNER=<講師から案内された Owner>' >> ~/.bashrc
source ~/.bashrc
```

## 3.2 クローン

担当するリポジトリをクローンします。

```bash
cd ~/work
gh repo clone "$GH_OWNER/training-pfe-loan-application-service"
```

まとめてクローンする場合:

```bash
cd ~/work
for r in loan-application-service loan-status-service loan-notification-service loan-portal-service; do
  gh repo clone "$GH_OWNER/training-pfe-$r"
done
```

> クローンは **サーバーの上で** 行います。PC にクローンして Dev Container で開くと、ファイルが SSH 越しに同期されないため、この構成では動きません。

## 3.3 Dev Container で開く

1. VS Code で **File → Open Folder...** を選び、`~/work/training-pfe-loan-application-service` を開きます。
2. 右下に「Reopen in Container」の通知が出たらクリックします。出ない場合は、コマンドパレット(`Ctrl+Shift+P`)から **Dev Containers: Reopen in Container** を実行します。
3. 初回はイメージの取得と拡張機能のインストールで数分かかります。
4. 左下に `Dev Container: training-pfe-loan-application-service @ ssh: pfe-dev` のように表示されれば完了です。

`devcontainer.json` を変更したときや、コンテナの調子がおかしいときは、**Dev Containers: Rebuild Container** を実行します。

### Dev Container の主な設定

各リポジトリの `.devcontainer/devcontainer.json` は、次の方針で書いています(Spring Boot の例。抜粋)。

```jsonc
{
  "name": "loan-application-service",
  // 言語のツールが入ったイメージ。タグは versions.env に合わせる
  "image": "mcr.microsoft.com/devcontainers/java:25",
  "features": {
    // サーバーの Docker Engine をコンテナの中から使う(docker.sock を共有)
    "ghcr.io/devcontainers/features/docker-outside-of-docker:1": { "moby": false },
    "ghcr.io/devcontainers/features/kubectl-helm-minikube:1": {
      "version": "1.37.3",
      "helm": "4.3.2",
      "minikube": "none"
    },
    "ghcr.io/devcontainers/features/github-cli:1": { "version": "2.106.1" }
  },
  // サーバーのネットワークをそのまま使う。localhost で依存サービスや KinD に届く
  "runArgs": ["--network=host"],
  // ソースをサーバーと同じパスにマウントする(下のポイントを参照)
  "workspaceMount": "source=${localWorkspaceFolder},target=${localWorkspaceFolder},type=bind",
  "workspaceFolder": "${localWorkspaceFolder}",
  // マウント元のディレクトリを先に作る(無いと Docker が root の所有で作ってしまう)
  "initializeCommand": ["mkdir", "-p", "${localEnv:HOME}/.kube", "${localEnv:HOME}/.config/gh"],
  "containerEnv": {
    // Testcontainers が起動したコンテナに localhost で接続させる
    "TESTCONTAINERS_HOST_OVERRIDE": "localhost"
  },
  "mounts": [
    // 2.6 でログインした GitHub CLI の情報と、KinD の接続情報
    "source=${localEnv:HOME}/.config/gh,target=/home/vscode/.config/gh,type=bind",
    "source=${localEnv:HOME}/.kube,target=/home/vscode/.kube,type=bind",
    // 依存ライブラリのキャッシュ。コンテナを作り直しても再ダウンロードしない
    "source=pfe-m2-cache,target=/home/vscode/.m2,type=volume"
  ],
  // kind のインストール、キャッシュの volume の所有者の修正、gh auth setup-git
  "postCreateCommand": "bash .devcontainer/post-create.sh /home/vscode/.m2",
  "customizations": {
    "vscode": {
      "extensions": [
        "vscjava.vscode-java-pack",
        "vmware.vscode-boot-dev-pack",
        "humao.rest-client",
        "redhat.vscode-yaml"
      ]
    }
  }
}
```

ポイント:

- **Docker は「コンテナの外」のものを使う(docker-outside-of-docker)。** Testcontainers や `docker compose` が起動するコンテナは、Dev Container の兄弟として、サーバーの Docker Engine 上で動きます。
- **ネットワークはサーバーと共有する(`--network=host`)。** 依存サービス、Testcontainers のコンテナ、KinD の API サーバーのどれにも `localhost` で接続できます。代わりに、同時に起動するアプリのポートがぶつからないよう、サービスごとにポートを割り当てています(4.2 を参照)。テストで起動するアプリも、固定のポートを使わないようにしています(Quarkus の `quarkus.http.test-port=0` など)。
- **ソースはサーバーと同じパスにマウントする(`workspaceMount` / `workspaceFolder`)。** コンテナの中から `docker compose` や Testcontainers がバインドマウント(`./dev/wiremock` など)を指定すると、そのパスを解釈するのはサーバーの Docker Engine です。既定の `/workspaces/<リポジトリ名>` のままだと、サーバーにはそのパスが無いため、空のディレクトリがマウントされてしまいます。コンテナの中のパスをサーバーの `~/work/<リポジトリ名>` とそろえることで、この問題を避けています。
- **ツールのバージョンは固定する。** kubectl、Helm、GitHub CLI は feature のオプションで、kind は `.devcontainer/post-create.sh` で、`versions.env` の値に固定しています。
- **イメージのユーザーは言語によって違う。** Java と Go のイメージは `vscode`、Node.js のイメージは `node` です。マウント先(`/home/vscode/...` / `/home/node/...`)もそれに合わせています。
- **認証の情報はサーバーのものを使う。** GitHub CLI のログインの情報(`~/.config/gh`)と Git の設定(`~/.gitconfig`)はサーバーから引き継ぐので、コンテナの中でのログインは不要です。

## 3.4 make のターゲット

言語にかかわらず、どのリポジトリでも同じ名前のターゲットを使います。CI(GitHub Actions と Tekton)も同じターゲットを呼びます。

| ターゲット | 内容 |
|---|---|
| `make help` | ターゲットの一覧を表示する |
| `make build` | コンパイルとパッケージの作成 |
| `make test` | 単体テスト(Testcontainers を使うテストを含む) |
| `make lint` | 静的解析とフォーマットのチェック |
| `make fmt` | フォーマットの自動修正 |
| `make deps-up` / `make deps-down` | 依存サービス(`compose.yaml`)の起動と停止(4章を参照) |
| `make run` | アプリをローカルで起動する(ホットリロードあり) |
| `make conformance` | 起動中のアプリに対して API の conformance テストを実行する(4章を参照。各リポジトリで OpenAPI の定義を作るときに追加する) |
| `make image` | コンテナイメージを作る。`REGISTRY`(例: `docker.io/<namespace>`)を指定すると push する。指定しないときはサーバーの Docker に入れるだけ |
| `make clean` | ビルドの成果物を消す |

イメージのタグは `sha-<コミットの短い SHA>` です(開発方針 1.4)。

このほか、依存サービスの中身を確認するためのターゲット(`make psql`、`make kafka-consume` など)があります。リポジトリによって使う依存サービスが違うので、`make help` で確認してください(4.6 を参照)。

## 3.5 言語ごとの中身

`make` のターゲットは、次のコマンドを呼んでいます。ふだんは `make` を使い、細かい操作をしたいときだけ直接コマンドを使います。

| ターゲット | Spring Boot(application) | Quarkus(status) | Go(notification ほか) | Next.js(portal) |
|---|---|---|---|---|
| `build` | `./mvnw -B package -DskipTests` | `./mvnw -B package -DskipTests` | `go build -o bin/ ./cmd/...` | `npm ci && npm run build` |
| `test` | `./mvnw -B verify` | `./mvnw -B verify` | `go test ./...` | `npm test`(Vitest) |
| `lint` | Spotless のチェック | Spotless のチェック | `go vet` と `golangci-lint` | `npm run lint`(ESLint)と `npm run typecheck`(tsc) |
| `run` | `./mvnw spring-boot:run` | `./mvnw quarkus:dev` | `go run ./cmd/<name>` | `npm run dev` |
| `image` | Jib | Quarkus の container-image(Jib) | ko | `docker buildx build`(Dockerfile) |

- Java は Maven Wrapper(`./mvnw`)を使うので、Maven を別に入れる必要はありません。
- Go のサービスは `cmd/<name>/main.go` の構成にしています。golangci-lint と ko は、`make` がリポジトリの `bin/` にバージョン付きで入れます(初回だけ時間がかかります)。
- Next.js の `npm ci` は、`package.json` か `package-lock.json` が変わったときだけ実行されます。

## 3.6 依存ライブラリの取得とプロキシ

初回のビルドでは、依存ライブラリをインターネットから取得します。取得したものは Docker の volume にキャッシュされるので、コンテナを作り直しても再取得はしません。

プロキシがある環境では、次の点に注意してください。

| ツール | プロキシの設定 |
|---|---|
| Go、npm、`curl` | 環境変数 `HTTPS_PROXY` などを使う(2.7 の `~/.docker/config.json` の設定で、コンテナに自動で渡される) |
| Maven | 環境変数を使わない。`~/.m2/settings.xml` に `<proxies>` を書く |

社内の Maven や npm のミラー(Nexus、Artifactory など)を使う場合も、同じファイルに設定します。

## 3.7 単体テスト

### 方針

- **DB やメッセージングを使うコードは、本物のミドルウェアでテストする。** H2 などの組み込みの代替品やモックは使わず、Testcontainers で PostgreSQL / Valkey / Kafka のコンテナを起動してテストします。代替品との動作の違いによる不具合を防ぐためです。
- **他のサービスの API は模擬する。** Java は WireMock、Go は `net/http/httptest`、Next.js は MSW を使います。
- **`make test` は、Testcontainers を使うテストも含めてすべて実行する。** CI と同じ内容を手元で確認できるようにするためです。

| 言語 | テストの道具 |
|---|---|
| Spring Boot | JUnit 5、Spring Boot Test、Testcontainers(`@ServiceConnection` で接続先を自動設定) |
| Quarkus | JUnit 5、`@QuarkusTest`、Dev Services(内部で Testcontainers を使い、テストのときに依存サービスを自動で起動) |
| Go | `testing`、testcontainers-go |
| Next.js | Vitest、Testing Library、MSW |

### 実行

```bash
make test
```

特定のテストだけを実行する場合:

```bash
./mvnw test -Dtest=LoanApplicationControllerTest     # Java
go test ./internal/notify/... -run TestSendApproved  # Go
npx vitest run src/app/apply                         # Next.js
```

VS Code のテストのビュー(フラスコのアイコン)からも、テストの実行やデバッグができます。

### テストデータ

テストデータには、**架空の値だけを使ってください。** 実在の人の氏名、住所、口座番号、マイナンバーなどは、テストのコードにも、ローカルの DB にも入れません。与信審査の業務を題材にしていても、扱うのは常にダミーのデータです。

## 3.8 よくあるトラブル

| 症状 | 原因と対処 |
|---|---|
| コンテナの中で `docker ps` が `permission denied` になる | サーバーの `<user>` が `docker` グループに入っていない、または入ってからログインし直していない。2.4 を参照し、VS Code の接続も切って再接続する |
| Testcontainers が `Could not find a valid Docker environment` で失敗する | コンテナの中で `docker ps` が動くかを確認する。動かない場合は上の行と同じ |
| `make run` で `Address already in use` になる | 同じポートを使うアプリがすでに動いている。`ss -ltnp` で確認する(`--network=host` なので、ほかの Dev Container のアプリともポートを共有している) |
| `~/.kube` や `~/.config/gh` に書き込めない | マウント元のディレクトリを Docker が root 権限で作ってしまった(`initializeCommand` が入る前に作ったコンテナなど)。サーバーで `sudo chown -R <user>: ~/.kube ~/.config/gh` を実行し、コンテナを作り直す |
| `docker compose up` で、マウントしたディレクトリ(`./dev/wiremock` など)が空になる | ソースがサーバーと別のパスにマウントされている。`devcontainer.json` の `workspaceMount` / `workspaceFolder` を確認し、**Dev Containers: Rebuild Container** を実行する |
| `git push` で認証を求められる | サーバーで `gh auth status` を確認する。SSO の許可(2.6)を忘れていないかも確認する |

## 3.9 PR を出すまで

ブランチの運用は、開発方針に従います。

```bash
git switch -c feature/123-add-income-check   # main から切る。<issue 番号>-<短い説明>
# 実装する
make lint test
git push -u origin HEAD
gh pr create --base main --fill
```

PR を出すと、CI が `make lint` と `make test` などを実行します。
