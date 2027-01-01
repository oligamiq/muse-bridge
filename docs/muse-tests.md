# Muse Bridge の組み合わせ試験

開発者向け。Linux の作業用 PC でリポジトリのルートから実行する。Muse VM での操作は不要。Node.js、Bash、GNU coreutils、gzip、bubblewrap (`bwrap`)、非特権ユーザー名前空間が必要。`/usr/bin/node` があり `/bin` と `/lib` が `/usr` 配下を指す環境を想定している。

```sh
node setup/test.js
node setup/matrix.js transport
node setup/matrix.js runtime
node setup/matrix.js api
node setup/matrix.js change
node setup/matrix.js restart
node setup/matrix.js watch
```

| 試験 | 件数 | 合格条件 |
| --- | ---: | --- |
| `transport` | 720 | 生成した SH が 256 KiB 以内。復号内容が一致し、実際のラッパーから起動して通信先一覧を書き、プロキシのない閉域で `download_failed` / `missing_proxy` を記録する。 |
| `runtime` | 180 | 復号した処理を複数周期実行し、認証キーの送信回数、unit、SSH、公開範囲、exit node、Rust、`path_sync=ok`、`ready`、成功マーカーを確認する。 |
| `api` | 225 | PC 上の生成 API が設定変更 153 通りで期待する SH を出力し、SSH 専用と MCP ありの間の 72 通りを拒否する。 |
| `change` | 153 | 同じ隔離環境で登録済みの状態から前後の SH の処理を順に実行する。SSH、Serve / Funnel、プロキシの起動時設定、exit node 選択、Rust の状態を再確認する。変更なしも含む。 |
| `restart` | 15 | 初回起動後に CRLF の `muse-restart.txt` を配置。要求が一度だけ処理され、認証キーを再送せず `ready` に戻る。systemd の依存関係による停止は模擬する。exit node 経由の確認が選択前に走らないことも確認する。 |
| `watch` | 15 | 接続後のオフラインを模擬し、3回目だけTailscaleの再起動を要求すること、再接続とログ記録、警告原文の除外を確認する。 |

基本構成は SSH 専用、非公開 MCP、非公開 MCP＋SSH、Funnel MCP、Funnel MCP＋SSH の 5 種類。それぞれ追加機能なし、exit node、exit node＋Rust の 3 種類で計 15 構成。設定変更ではこの 15 構成を総当たりする。

`runtime` は 15 構成 × DERP 4 指定（自動、地域、個別ノード、全地域）× 認証 3 状態（初回、登録済み、再認証）。`transport` はさらに LF、CRLF、混在、末尾改行なしの 4 形式を試す。DERP の地域・ノードは代表値を使用する。

`api` は一時 HOME と localhost を使う。他の 5 試験は外部通信とホストの systemd を隔離する。`runtime`、`change`、`restart`、`watch` ではダウンロード済み資材、systemd、Tailscale CLI、MCP と HTTPS の応答、Rust 導入ジョブを模擬する。`maxMs` は `transport` ではラッパーが記録した実行時間、他の試験では計測対象の1周期の処理時間の最大値。実際のログイン、外部疎通、ビルド、VM リセット後の復旧は別途実機で確認する。

並列数は `MATRIX_JOBS` で 1〜4 に絞れる。失敗時は一時ディレクトリに出力される JSON の `id` を使って対象を絞れる。例：

```sh
MATRIX_JOBS=1 node setup/matrix.js change 1 '^ssh-none->ssh-exit$'
```

## インストールの再利用と確認間隔（2027-01-02、Linux）

公開用テンプレート SHA-256 `1f6b2d50000d2f344cdcd1a71488164f9578f7d7d82a39577230dd0d2a674892`。

- 閉域で Desktop Commander 0.3.6 と lock に基づく npm 依存ファイルから作成した 230,615,040 バイトの tar を使用。非 root で空の実行領域から復元し、npm を再実行せずに再利用できた。`dist/index.js` の改変後は不一致を検出し、同じ tar から復元できた。別の試験でプロキシなしで公開資材のハッシュを再確認した。
- 準備用と npm 用の unit は `systemd-analyze verify` で検証。閉域試験でキャッシュのシンボリックリンク拒否、履歴の重複防止、正常時の確認の省略と5分・15分経過後の再確認を検査した。時刻と疎通結果は模擬した。
- `transport` は Funnel＋SSH＋exit node、自動地域の12件に合格。`api` は生成153件、仕様どおりの拒否72件。Rust の既存環境の基準作成と再利用は代替の実行ファイルで確認した。
- 復元した実物を外部ネットワークから隔離し、読み取り専用で起動。ループバックで `initialize`、`tools/list`、`tools/call`（`start_process`）がいずれも HTTP 200 になり、子プロセスにプロキシ設定が渡った。
- Muse VM 上での systemd による保存・復元、Rust の実物の取得、長時間運転は未確認。保存用コピーが固定ハッシュに一致しない環境では、再構築時に公開資材から準備する。

## 接続の自動復旧とログ（2026-12-31、Linux）

公開用テンプレート SHA-256 `2ce3c64e68cda8cf6f8e535189bafe6208b7bb6ebf86267aee39b691f8eada14`。

- `watch` 15/15（計測対象の最長2.357秒）、`restart` 15/15、`transport` 代表96/96、`change` 代表4/4、生成APIは153件生成・72件拒否。
- 閉域でv5の実行ファイルの起動を確認。模擬時計と模擬サービスで、タイムアウト3回、監視間隔が空いたときの連続回数リセット、認証・端末名・証明書エラー時の抑止、10分間の待機、直近1時間3回の上限と解除、停止指定、復旧記録、ログ240件の上限、リンク拒否を確認。
- PCのsystemdユーザーサービスで試験用プロセスを `try-restart` し、実行IDの変化を確認。運用中のMuse VMで切断や自動復旧は試していない。

## 制御接続のIPv4を事前確認する版（2026-12-31、Linux）

公開用テンプレート SHA-256 `23483f74f2d86d548739f332019b28ae1edbd13cfa404ef2eeaf627ddf070384`。

- `transport` はSSH単独とFunnel＋SSH＋Rustの代表96/96、最長2.199秒。模擬 `restart` 15/15、`change` 代表4/4、生成APIは153件生成・72件拒否。
- v4のunit 18通りが旧版の出力と一致。旧マップなしのunit移行と再試行試験の入力を修正し、公開版v5で閉域起動・移行試験と重複除外・未確認IPだけの再試行試験に合格。
- Goの単体試験と、上流の `TestControlHTTP/no_proxy` にテスト用ダイヤラーを差し込む閉域試験を実施。確認済み1台目の失敗後に2台目に接続し、全候補失敗時には標準のDialPlanに戻った。上流テストの証明書には警告が出るため、この試験はNoise接続の順序のみを評価。実際のTLS事前確認は[PCで別途実測](muse-network-notes.md)。Muse VMでの数時間後の挙動は未確認。

## IPv4とDNS復旧先を限定した版（2026-12-30、Linux）

公開用テンプレート SHA-256 `c00c134c783cf8e8120eeeba8f128f0c054a7dccf79b4be92adafe5eba3047b4`。

- `transport` はSSH単独とFunnel＋SSH＋Rustの代表96/96、最長1.928秒。`restart` は模擬15/15、`change` は代表4/4、生成APIは153件生成・72件拒否。
- v3のunit 18通りを旧コードの出力と比較して一致。v4公開アーカイブで閉域起動・移行試験に合格。IPv6ソケットを禁止したsystemdユーザーサービスでも未登録の実物デーモンが `NeedsLogin` に到達。
- ループバックのTLS試験では接続ポートを未使用の高位ポートに差し替え、ホスト名一致で成功、不一致で失敗。[PCでのDNS復旧試験](muse-network-notes.md)も実施。更新後のMuse実機での長時間の許可要求は未確認。

## Captive Portal 検出を除外した版（2026-12-30、Linux）

公開用テンプレート `52ef64c989f746a46d934cef20938d7754fa33a6fc2c01568768a1c25f16a86a`（SHA-256）。

- `transport`：720/720、最長 3.605 秒。どの通信先一覧にも80番がないことを確認。
- `restart`：初回は `serve-none` が `path_sync=unavailable` で 14/15。全件再実行で 15/15、最長 1.944 秒。最初の同期失敗の原因は未確定。
- `api`：生成153件、仕様どおりの拒否72件。`change` は代表4件を再試験して合格。
- [リリースの配布ファイル](https://github.com/oligamiq/tailscale-muse/releases/tag/muse-v1.104.5-3) で閉域試験と旧版の unit 移行試験を実施。実際の TCP 接続試行の比較は[通信環境の観測記録](muse-network-notes.md)を参照。

## 通信確認と再起動（2026-12-30、Linux）

公開用テンプレート `76daa10fe5746616975b440ac13238dc2c597445ff1c3c3bb2df3f697d5a2534`（SHA-256）。

- `transport`：720/720、最長 2.285 秒。通信先一覧と直接接続ジョブの投入を確認し、プロキシがない環境で取得処理が停止するところまで実行した。
- `restart`：15/15、最長 2.026 秒。別の閉域試験でシンボリックリンク、ハードリンク、誰でも書けるファイル、不正な内容を拒否し、末尾改行なし、LF、BOM 付き CRLF で要求を一度ずつ受け付けた。
- ローカルの模擬プロキシで、ダウンロード先 3 ホストと exit node 経由の 3 ホストに対する CONNECT を確認。UDP の STUN 要求と応答はループバックで確認した。Muse の許可画面の件数と実機でのファイルによる再起動は未確認。

## 実行記録（2026-12-28、Linux）

公開用テンプレート `566f7f8392ec9d1c5b4af39bd20ff01fb5925ecf416c9977875f35382509749d`（SHA-256）で確認。

- `transport`：720/720、最長 5.832 秒。
- `runtime`：初回 177/180。3 件は `ready` でも `path_sync=unavailable` だった。該当 3 件を単独で再試験し、その後 2 並列で全件を再実行して 180/180、最長 2.038 秒。初回の同期失敗の原因は未確定。
- `api`：生成 153 件、仕様どおりの拒否 72 件。
- `change`：公開版で 153/153、最長 1.867 秒。先行する開発版の試験では 2 件が失敗し、単独での再試験では両方とも合格した。初回は終了理由を特定できず、以後は終了コードとシグナルも記録する。
- 閉域の実物 `tailscaled` で、起動時の設定に従って `127.0.0.1:17868` の待ち受けが有効→無効→有効になることを確認した。実際の exit node への接続はこの試験に含まれない。
