# Muse Bridge の組み合わせ試験

開発者向け。Linux の作業用 PC でリポジトリのルートから実行する。Muse VM での操作は不要。Node.js、Bash、GNU coreutils、gzip、bubblewrap (`bwrap`)、非特権ユーザー名前空間が必要。`/usr/bin/node` があり `/bin` と `/lib` が `/usr` 配下を指す環境を想定している。

```sh
node setup/test.js
node setup/matrix.js transport
node setup/matrix.js runtime
node setup/matrix.js api
node setup/matrix.js change
```

| 試験 | 件数 | 合格条件 |
| --- | ---: | --- |
| `transport` | 720 | 生成した SH が 256 KiB 以内。復号内容が一致し、実際のラッパーから起動して通信先一覧を書き、プロキシのない閉域で `download_failed` / `missing_proxy` を記録する。 |
| `runtime` | 180 | 復号した処理を複数周期実行し、認証キーの送信回数、unit、SSH、公開範囲、exit node、Rust、`path_sync=ok`、`ready`、成功マーカーを確認する。 |
| `api` | 225 | PC 上の生成 API が設定変更 153 通りで期待する SH を出力し、SSH 専用と MCP ありの間の 72 通りを拒否する。 |
| `change` | 153 | 同じ隔離環境で登録済みの状態から前後の SH の処理を順に実行する。SSH、Serve / Funnel、プロキシの起動時設定、exit node 選択、Rust の状態を再確認する。変更なしも含む。 |

基本構成は SSH 専用、非公開 MCP、非公開 MCP＋SSH、Funnel MCP、Funnel MCP＋SSH の 5 種類。それぞれ追加機能なし、exit node、exit node＋Rust の 3 種類で計 15 構成。設定変更ではこの 15 構成を総当たりする。

`runtime` は 15 構成 × DERP 4 指定（自動、地域、個別ノード、全地域）× 認証 3 状態（初回、登録済み、再認証）。`transport` はさらに LF、CRLF、混在、末尾改行なしの 4 形式を試す。DERP の地域・ノードは代表値を使用する。

`api` は一時 HOME と localhost を使う。他の 3 試験は外部通信とホストの systemd を隔離する。`runtime` と `change` ではダウンロード済み資材、systemd、Tailscale CLI、MCP と HTTPS の応答、Rust 導入ジョブを模擬する。`maxMs` は `transport` ではラッパーが記録した実行時間、他の 2 試験では 1 周期の処理時間の最大値。実際のログイン、外部疎通、ビルド、VM リセット後の復旧は別途実機で確認する。

並列数は `MATRIX_JOBS` で 1〜4 に絞れる。失敗時は一時ディレクトリに出力される JSON の `id` を使って対象を絞れる。例：

```sh
MATRIX_JOBS=1 node setup/matrix.js change 1 '^ssh-none->ssh-exit$'
```
