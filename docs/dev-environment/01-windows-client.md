# 1. Windows 11 の PC の準備

手元の PC に入れるのは、VS Code と、その拡張機能 2 つだけです。JDK、Go、Node.js、Git、Docker は **PC には入れません**(すべてサーバー側の Dev Container に入っています)。

## 1.1 必要なもの

| もの | 用途 | 管理者権限 |
|---|---|---|
| VS Code(User Installer) | エディター | 不要 |
| VS Code の拡張機能 **Remote - SSH**(`ms-vscode-remote.remote-ssh`) | サーバーへの接続 | 不要 |
| VS Code の拡張機能 **Dev Containers**(`ms-vscode-remote.remote-containers`) | サーバー上の Dev Container を開く | 不要 |
| OpenSSH クライアント | SSH の接続と鍵の作成 | Windows 11 に標準で入っている |
| ブラウザ | 画面の確認(ポート転送で開く。4.5 を参照) | — |

- 2 つの拡張機能は、まとめて入る **Remote Development**(`ms-vscode-remote.vscode-remote-extensionpack`)でもかまいません。
- 言語ごとの拡張機能(Java、Go、ESLint など)は、PC には入れません。Dev Container を開くと、コンテナの中に自動で入ります。

## 1.2 VS Code のインストール

1. https://code.visualstudio.com/ から **User Installer**(x64 または Arm64)をダウンロードして実行します。System Installer は管理者権限が必要なので使いません。
2. インストールのときに「PATH への追加」を選んでおくと、PowerShell から `code` コマンドを使えます。
3. VS Code を起動し、拡張機能のビューで `Remote - SSH` と `Dev Containers` を検索してインストールします。

社内のルールで Marketplace に接続できない場合は、管理者に配布方法を確認してください。

## 1.3 SSH クライアントの確認

PowerShell で次を実行し、バージョンが表示されることを確認します。

```powershell
ssh -V
```

表示されない場合は、「設定」→「システム」→「オプション機能」で **OpenSSH クライアント** を追加します(社内の PC では管理者に依頼が必要なことがあります)。

## 1.4 SSH の鍵の作成

サーバーへのログインに使う鍵を作ります。すでに使っている鍵があれば、それを使ってもかまいません。

```powershell
ssh-keygen -t ed25519 -C "pfe-dev"
```

- 保存先はそのまま(`C:\Users\<ユーザー名>\.ssh\id_ed25519`)で Enter を押します。
- パスフレーズは設定することを推奨します。

公開鍵(`id_ed25519.pub`)をサーバーに登録します。勉強会では、講師に公開鍵を渡して登録してもらう場合があります。パスワードでのログインが許可されている場合は、自分で登録できます。

```powershell
# <user> と <server> は講師から案内されたものに置き換える
type $env:USERPROFILE\.ssh\id_ed25519.pub | ssh <user>@<server> "mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
```

`Bad owner or permissions` と表示されて失敗する場合は、1.8 を参照してください。

> この鍵は **PC からサーバーへのログイン専用** です。GitHub への認証は、サーバー側で GitHub CLI を使って行います(2.6 を参照)。PC の鍵を GitHub に登録する必要はありません。

## 1.5 SSH の接続設定

`C:\Users\<ユーザー名>\.ssh\config` に接続先を書いておきます(ファイルが無ければ作ります)。

```
Host pfe-dev
    HostName <サーバーのホスト名または IP アドレス>
    User <user>
    IdentityFile ~/.ssh/id_ed25519
    ServerAliveInterval 60
```

PowerShell で接続できることを確認します。

```powershell
ssh pfe-dev
```

初回はホストの鍵の確認が出るので、`yes` と入力します。

`Bad owner or permissions on ...\.ssh\config` と表示されて接続できない場合は、1.8 を参照してください。

## 1.6 VS Code からサーバーに接続

1. VS Code の左下の `><` アイコン(リモートのインジケーター)をクリックし、**Connect to Host...** → `pfe-dev` を選びます。
2. 初回は、サーバーの OS の種類を聞かれるので **Linux** を選びます。サーバーに VS Code Server が自動でインストールされます。
3. 左下に `SSH: pfe-dev` と表示されれば接続できています。

サーバー側の準備(2章)が済んでいれば、続けて 3章に進みます。

## 1.7 プロキシがある環境の場合

| 症状 | 対処 |
|---|---|
| 拡張機能をインストールできない | VS Code の設定 `http.proxy` にプロキシを設定する |
| サーバーに VS Code Server をインストールできない(サーバーがインターネットに出られない) | VS Code の設定で `"remote.SSH.localServerDownload": "always"` にする。PC で VS Code Server をダウンロードしてから、SSH でサーバーに転送する |

サーバー側のプロキシの設定は 2.7 を参照してください。

## 1.8 `Bad owner or permissions` と表示される場合

`ssh pfe-dev` を実行したときや、VS Code から接続したときに、次のようなエラーで失敗することがあります。1.4 の鍵を登録するコマンドも、同じエラーで失敗します。

```
Bad owner or permissions on C:\\Users\\<ユーザー名>/.ssh/config
```

### 原因

Windows の OpenSSH は、`.ssh` の中のファイル(`config` や秘密鍵)の権限を、Windows のアクセス権(ACL)で確認しています。本人、`SYSTEM`、`Administrators` 以外のアカウントに書き込みの権限があると、そのファイルを使いません。

次のような場合に起こります。

- ユーザーのフォルダ(`C:\Users\<ユーザー名>`)に、ほかのユーザーの権限が付いていて、それが `.ssh` に引き継がれている。
- `.ssh` のファイルを、ほかのユーザーで作ったり、別の PC からコピーしたりした。

> Git Bash の `chmod 600` では直りません。Git Bash の `chmod` は Windows の ACL を変えず、`ls -l` で見えるパーミッションも ACL から作った見かけの値です。なお、Git Bash に付いている ssh はこの確認をしないので、Git Bash からは接続できることがあります。VS Code が使うのは Windows の `ssh.exe` なので、ACL を直す必要があります。

### 確認

PowerShell で次を実行し、権限が付いているアカウントを見ます。

```powershell
icacls "$env:USERPROFILE\.ssh\*"
```

`NT AUTHORITY\SYSTEM`、`BUILTIN\Administrators`、自分のアカウントの 3 つ以外が表示されたら、それが原因です(`Users`、`Everyone`、ほかのユーザー名など)。

### 対処

PowerShell で次を実行します。管理者権限は不要です。

```powershell
$ssh = "$env:USERPROFILE\.ssh"
# フォルダの継承を切り、本人・SYSTEM・Administrators にだけ権限を付ける
# (SYSTEM と Administrators は、Windows の表示言語に左右されないように SID で指定する)
icacls $ssh /inheritance:r /grant:r "${env:USERNAME}:(OI)(CI)F" "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-544:(OI)(CI)F"
# 中のファイルを、フォルダの権限に合わせ直す
icacls "$ssh\*" /reset
# 確認: 3 つのアカウントだけになっていれば OK
icacls "$ssh\*"
```

そのあと、`ssh pfe-dev` で接続できることを確認してから、1.6 をやり直します。

社内の PC で、ユーザーのフォルダの権限が管理者によって設定されている場合は、上の操作をしてよいか管理者に確認してください。

## 1.9 確認のチェックリスト

- [ ] VS Code(User Installer)が入っている
- [ ] Remote - SSH と Dev Containers の拡張機能が入っている
- [ ] `ssh pfe-dev` でサーバーにログインできる
- [ ] VS Code から `pfe-dev` に接続でき、左下に `SSH: pfe-dev` と表示される
