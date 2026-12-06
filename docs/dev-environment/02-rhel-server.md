# 2. RHEL 10 のサーバーの準備

開発者ごとに 1 台の RHEL 10 のサーバーを使います。この章の 2.1〜2.5 と 2.7〜2.8 は sudo の権限が必要です。勉強会では、講師が事前に済ませておきます。開発者が自分で行うのは 2.6(Git と GitHub の認証)です。

## 2.1 サーバーの要件

| 項目 | 最低 | 推奨 | 補足 |
|---|---|---|---|
| CPU | 4 vCPU | 8 vCPU | Java のビルドと KinD を同時に動かすため |
| メモリ | 16 GB | 32 GB | KinD に監視スタックや Kafka を載せる章があるため |
| ディスク | 80 GB | 150 GB | 大半は `/var/lib/docker`(イメージ、Dev Container、KinD のノード) |
| OS | RHEL 10 | | サブスクリプションを登録済みで、`dnf` でパッケージを入れられること |

開発者のアカウント(以降 `<user>`)を作り、1.4 の公開鍵を `~/.ssh/authorized_keys` に登録しておきます。

## 2.2 基本のパッケージ

```bash
sudo dnf -y install git make dnf-plugins-core
```

## 2.3 Docker Engine のインストール

Docker の公式の手順(https://docs.docker.com/engine/install/rhel/ 。RHEL 8 / 9 / 10 をサポート)に従います。

RHEL に標準で入っている Podman などは、Docker の公式パッケージとぶつかるため先に削除します(入っていなければ「該当なし」と表示されるだけです)。

```bash
sudo dnf remove docker docker-client docker-client-latest docker-common docker-latest \
  docker-latest-logrotate docker-logrotate docker-engine podman runc
```

リポジトリを追加してインストールし、起動します。

```bash
sudo dnf config-manager --add-repo https://download.docker.com/linux/rhel/docker-ce.repo
sudo dnf -y install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo systemctl enable --now docker
```

GPG の鍵の確認を求められたら、フィンガープリントが `060A 61C5 1B55 8A7F 742B 77AA C52F EB6B 621E 9F35` であることを確かめてから受け入れます。

> **なぜ Podman ではなく Docker Engine なのか**: KinD の Podman 対応は実験的な扱いで、Dev Containers と Testcontainers も Docker を前提にした機能が多いためです。

## 2.4 docker コマンドを sudo なしで使う

```bash
sudo usermod -aG docker <user>
```

グループの変更は、**ログインし直した後に起動したプロセスにだけ**反映されます。すでに動いているシェルや、VS Code Server(VS Code がサーバー上で動かしているプロセス)には反映されません。次の手順で反映します。

1. SSH でログインしているシェルは、いったんログアウトしてログインし直します。
2. VS Code から接続している場合は、コマンドパレット(`Ctrl+Shift+P`)から **Remote-SSH: Kill VS Code Server on Host...** を実行し、`pfe-dev` を選びます。切断されたら、もう一度接続します(1.6)。

> VS Code のウィンドウを閉じて接続し直すだけでは、反映されないことがあります。ウィンドウを閉じてもサーバー側の VS Code Server は動き続けていて、再接続するとそこにつながり直すためです。また、ターミナルの永続セッションの機能で、前のシェルがそのまま復元されることもあります。3章の Dev Containers の拡張機能は VS Code Server から `docker` コマンドを実行するので、`newgrp docker` でそのシェルだけ反映しても解決しません。

VS Code のターミナルで、次のように確認します。

```bash
id <user>   # 登録されているグループ。docker が含まれていれば、usermod は成功している
id          # 今のシェルが持っているグループ。docker が含まれていれば、反映されている
```

`id <user>` には `docker` があるのに `id` には無い場合は、まだ反映されていません。上の 2 をやり直してください。うまくいかない場合は、PC の PowerShell から `ssh pfe-dev "pkill -u <user> -f .vscode-server"` を実行してから接続し直すか、サーバーを再起動します。

> `docker` グループに入ると、実質的に root と同じ権限を持つことになります。このサーバーは開発者 1 人で使う前提なので許容していますが、共用のサーバーではこの設定をしないでください。

## 2.5 カーネルパラメーター

KinD と VS Code のファイル監視のために、inotify の上限を引き上げます。あわせて、後の章で使う SonarQube のために `vm.max_map_count` も設定しておきます。

```bash
sudo tee /etc/sysctl.d/90-pfe-dev.conf <<'EOF'
# KinD(複数ノード)と VS Code のファイル監視
fs.inotify.max_user_watches = 524288
fs.inotify.max_user_instances = 512
# SonarQube(Elasticsearch を内蔵)
vm.max_map_count = 524288
EOF
sudo sysctl --system
```

## 2.6 Git と GitHub の認証(開発者が行う)

ここからは開発者が自分のアカウントで行います。PowerShell の `ssh pfe-dev`、または VS Code で `pfe-dev` に接続してターミナルを開いて実行してください。

### Git の設定

```bash
git config --global user.name "<名前>"
git config --global user.email "<GitHub に登録したメールアドレス>"
git config --global init.defaultBranch main
```

Dev Container は、起動のときにこの `~/.gitconfig` を自動でコンテナにコピーします。

### GitHub CLI のインストールとログイン

GitHub への認証は GitHub CLI(`gh`)で行い、Git の操作は HTTPS を使います。

```bash
sudo dnf config-manager --add-repo https://cli.github.com/packages/rpm/gh-cli.repo
sudo dnf -y install gh --repo gh-cli
```

ログインします。表示される手順に従い、PC のブラウザで認証コードを入力します。

```bash
gh auth login --hostname github.com --git-protocol https --web
gh auth setup-git
gh auth status
```

- **会社の GitHub Organization で SAML SSO が有効な場合**: ブラウザでの認証のときに、その Organization へのアクセスを許可(Authorize)してください。許可していないと、Organization の private リポジトリをクローンできません。
- **GitHub Enterprise Server(自社ホスト)の場合**: `--hostname` にそのホスト名を指定します。

ログインの情報は `~/.config/gh/` に保存されます。Dev Container はこのディレクトリをマウントして使うので、コンテナの中で再度ログインする必要はありません(3.3 を参照)。

## 2.7 プロキシがある環境の場合

サーバーがプロキシ経由でしかインターネットに出られない場合は、次の 4 か所に設定します。

| 対象 | 設定する場所 |
|---|---|
| `dnf` | `/etc/dnf/dnf.conf` に `proxy=http://<proxy>:<port>` |
| Docker デーモン(イメージの pull) | `/etc/docker/daemon.json` の `"proxies"`(設定後に `sudo systemctl restart docker`) |
| コンテナの中(Dev Container、ビルド) | `~/.docker/config.json` の `"proxies"`。コンテナに `HTTP_PROXY` などが自動で渡される |
| シェル(`git`、`gh`、`curl`) | `~/.bashrc` で `HTTP_PROXY` / `HTTPS_PROXY` / `NO_PROXY` を export |

`/etc/docker/daemon.json` の例:

```json
{
  "proxies": {
    "http-proxy": "http://proxy.example.com:8080",
    "https-proxy": "http://proxy.example.com:8080",
    "no-proxy": "localhost,127.0.0.1,.svc,.cluster.local"
  }
}
```

Maven と npm は、それぞれのプロキシの設定も必要になることがあります(3.6 を参照)。

## 2.8 ネットワークとセキュリティ

- **ファイアウォールのポートは開けません。** アプリや管理画面は、VS Code のポート転送で PC のブラウザから開きます(4.5 を参照)。
- **Docker が公開したポートは firewalld の設定を経由しないことがあります。** そのため、各リポジトリの `compose.yaml` では、依存サービスのポートを `127.0.0.1` にだけ公開しています。
- **SELinux は Enforcing のままにします。** Docker Engine は既定では SELinux のラベル付けを行わないので、Dev Container のバインドマウントはそのまま動きます。`/etc/docker/daemon.json` で `selinux-enabled` を有効にすると、マウントに `:z` の指定が必要になるので、変更しないでください。

## 2.9 確認のチェックリスト

開発者のアカウントで次を実行します。

```bash
docker run --rm hello-world          # sudo なしで動く
docker compose version               # Compose v2 が入っている
sysctl fs.inotify.max_user_watches   # 524288
gh auth status                       # github.com にログインしている
git config --global user.email       # 設定したメールアドレス
```

KinD のクラスターは、勉強会の Ch2 で作ります。`kind` と `kubectl` のコマンドは Dev Container の中に入っているので、サーバーに直接入れる必要はありません。
