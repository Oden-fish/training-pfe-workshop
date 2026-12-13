# Ch5-4. プラットフォームの API を変更して、リリースする

今度はプラットフォームチームの立場で、API を変更してリリースする流れを見ます。プラットフォームの API も、アプリと同じく「PR → CI → バージョンを付けて配布 → 使う側がバージョンを上げる」の流れで変更します。

```
training-pfe-platform-apis           training-pfe-platform-gitops          クラスター
  PR(make lint test)                   bootstrap/values.yaml                 Configuration platform-apis
  タグ v0.2.0 → CI がパッケージを push   platformApis.version: v0.2.0 の PR ──▶ 新しいリビジョンが有効になり、
                                                                             すべての環境の XR が新しい Composition で作り直される
```

> この節の手順は、自分用の `training-pfe-platform-apis` と、パッケージを push できるレジストリが必要です。勉強会では講師がデモをします。

## 1. Composition を変えて、手元で確かめる

`training-pfe-platform-apis` の Dev Container で作業します。例として、Valkey が使うメモリの上限を、大きさに合わせて設定します(上限を超えたら古いキーから消す)。

`apis/keyvaluestore/composition-local.yaml` の `$sizes` に `maxmemory` を足し、Valkey の起動の引数に渡します。

```yaml
            {{- $sizes := dict
                  "small"  (dict "cpu" "10m" "memory" "32Mi"  "memoryLimit" "128Mi" "maxmemory" "96mb")
                  "medium" (dict "cpu" "50m" "memory" "128Mi" "memoryLimit" "512Mi" "maxmemory" "384mb") }}
```

```yaml
                      args: [valkey-server, --save, "", --maxmemory, {{ $size.maxmemory }}, --maxmemory-policy, allkeys-lru]
```

Composition の変更は、クラスターが無くても確かめられます。`make test` は、テスト用の XR(`test/cases/`)で Composition を展開し(`crossplane composition render`)、期待値と比べます。

```bash
make test             # Composition を変えたので、期待値との差分が出て失敗する
make test UPDATE=1    # 期待値を作り直す
git diff test/        # 差分が、意図した変更(valkey-server の引数)だけであることを確かめる
make lint
```

PR を出し、CI(`make lint test`)が通ったらマージします。`main` の CI が、パッケージ `platform-apis:v0.0.0-sha-<短い SHA>` を push します。

## 2. リリースする

動作を確かめたコミットにタグを付けます。CI が、同じ内容のパッケージを `platform-apis:v0.2.0` として push します。

```bash
git switch main && git pull
git tag v0.2.0
git push origin v0.2.0
```

## 3. クラスターに入れる

`training-pfe-platform-gitops` の `bootstrap/values.yaml` で、`platformApis.version` を `v0.2.0` に変える PR を出し、マージします。Argo CD が `Configuration` を更新すると、Crossplane が新しいパッケージを入れます。

```bash
kubectl get configurationrevisions   # 新しいリビジョンが Active、古いほうが Inactive になる
kubectl get deploy loan-cache -n loan-screening-dev -o jsonpath='{.spec.template.spec.containers[0].args}'; echo
```

Composition が変わると、それを使っているすべての XR が作り直されます。dev / staging / production の Valkey が、まとめて新しい設定になります。

## 補足

- **変更の影響**: プラットフォームの API の変更は、すべての環境、すべてのチームに一度に届きます。XRD の項目を消したり、意味を変えたりする変更は、使っている XR を壊すことがあります。互換性の無い変更は、新しいバージョン(`v1alpha2` など)の XRD を追加する形にします。
- **XR ごとに更新を遅らせる**: Crossplane は Composition の変更をリビジョンとして残します。XR に `spec.crossplane.compositionUpdatePolicy: Manual` を書くと、その XR は今のリビジョンのまま残り、新しい Composition に自動では切り替わりません(production だけ後から切り替える、などに使える)。
- **ロールバック**: `platformApis.version` を前のバージョンに戻す PR を出します。
