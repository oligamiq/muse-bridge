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

## 実行記録（2026-12-28、Linux）

公開用テンプレート `566f7f8392ec9d1c5b4af39bd20ff01fb5925ecf416c9977875f35382509749d`（SHA-256）で確認。

- `transport`：720/720、最長 5.832 秒。
- `runtime`：初回 177/180。3 件は `ready` でも `path_sync=unavailable` だった。該当 3 件を単独で再試験し、その後 2 並列で全件を再実行して 180/180、最長 2.038 秒。初回の同期失敗の原因は未確定。
- `api`：生成 153 件、仕様どおりの拒否 72 件。
- `change`：公開版で 153/153、最長 1.867 秒。先行する開発版の試験では 2 件が失敗し、単独での再試験では両方とも合格した。初回は終了理由を特定できず、以後は終了コードとシグナルも記録する。
- 閉域の実物 `tailscaled` で、起動時の設定に従って `127.0.0.1:17868` の待ち受けが有効→無効→有効になることを確認した。実際の exit node への接続はこの試験に含まれない。
