# 困ったとき・設定を変えたいとき

## Muse Bridgeが開かない・アカウントを連携できない

| 表示・症状 | 確認すること |
|---|---|
| `node` が見つからない | [Node.js公式サイト](https://nodejs.org/)で準備を確認し、コマンド入力画面を開き直す |
| `Cannot find module` と `setup/start.js` が表示される | `setup` と `docs` が両方見えるフォルダで実行したか確認。ZIPの中や `setup` の中からは実行しない |
| ブラウザで接続できない・起動時のURLを求められる | `node setup/start.js` を実行したPCで、最新のURLを `#` 以降も含めて開く。Muse Bridgeを起動し直すたびにURLは変わる |
| Cloudflareの接続や配備で止まる | 配備先アカウント、`workers.dev` の設定、Worker・KVの編集権限を確認。初回はWranglerの準備があるので認証画面を閉じない |
| GitHubの連携を確認できない | 個人アカウントで作成を承認し、Muse Bridgeのタブで「連携を確認」。作成済みの場合は重複作成する前に[GitHub Apps](https://github.com/settings/apps)を確認 |

## アップロードや接続許可の操作が見つからない

ファイルのアップロードは **Museアプリ専用** です。Museの設定変更と接続許可は **Muse Web版専用** です。ブラウザで「Muse Bridge のセットアップ」が開いている場合は、Muse Web版のタブに切り替えてください。

## Museに送った後、進んでいるか分からない

`workspace` 内の `muse-hook-status/status.txt` で `checked_at`（最終確認時刻、UTC）と `status` を確認します。見つからないときは `muse-hook-helper-v1-results.txt` に直近20件までの実行結果があります。`silent` は定期実行が応答したという意味です。

| 状況 | 次にすること |
|---|---|
| どちらのファイルもない、時刻が更新されない | Museからの登録結果で `muse-hook-helper` が有効か確認。同じものを重複登録しない |
| `helper_not_found` | アップロード前は正常な配置待ち。アップロード後も次の定期実行で同じ表示が続く場合は `workspace/muse-hook-helper-v1.sh` の場所と名前を確認 |
| `nonzero_exit` | 準備中にも出ます。`status.txt` の `progress` と `help` を確認 |
| `reauthentication_required` | 下の再認証手順で新しい一回用キーを使う |
| `identity_mismatch` | Tailscaleの端末一覧で名前の重複や変更を確認。別端末に誤接続しないため公開が保留されている |
| `exit_offline` / `exit_unavailable` | 選んだPCの電源・スリープ・Tailscaleの接続と承認、端末名を確認 |
| `rust=pending` が続く | 先に `egress=ok` が出るか確認。PCがスリープすると取得が中断することがある |
| ChatGPTで認証後に「接続できませんでした」 | **Museアプリ** の `workspace` → `muse-hook-status` → `status.txt` を確認。初回の準備は5〜10分が目安。`status=ready` になったら、[ChatGPT Plugins](https://chatgpt.com/plugins) の一覧に作成したプラグインがあれば「ツールを更新」を押す |
| ChatGPTで「アプリを更新できませんでした。もう一度お試しください」 | `status=downloading` なら準備中。`reason=budget` は次の定期実行でダウンロードを再開するという意味。`status=ready` になってから、削除や再認証をせずに「ツールを更新」をもう一度試す |
| `ready` なのにChatGPTで使えない | `…workers.dev/mcp/sh` の末尾、GitHubのユーザー名、プラグインのインストールを確認。`unauthenticated_http=401` は鍵なしの接続を拒否できたという正常な結果で、ChatGPTのログイン成功は別途確認が必要 |

## 通信許可が何度も出る・見逃した

Museの許可は**ホストとポートの組**ごとです。同じホストでも `:80` と `:443` は別です。`workspace/muse-network.txt` で、`ok` は接続成功、`pending` は未確認、`denied` は権限エラーです。結果は次の定期実行で反映され、未確認分は合計3回まで試します。通信失敗の原因が許可待ちかどうかは常に判別できるわけではありません。

`muse-v1.104.5-5` から、初回とこの版への更新時に `control` と `login` の許可が複数まとめて出ることがあります。「DERPの自動測定先」は自動のままで構いません。Muse VMで取得したIPv4をホスト名ごとに最大16件まで使い、重複するIPへの接続をまとめます。確認に成功したIPを同じホスト名への再接続で優先します。成功した候補がない場合や全候補で接続に失敗した場合は、通常の接続処理で新しいIPへの許可が必要になることがあります。

初回はTailscaleの制御先、選択した中継候補（HTTPSとUDPのSTUN）、設定済みのFunnelのホストを確認します。`download` はMuseのプロキシ経由でGitHubと配信先、MCPありならnpmも確認します。`exit` の通信は対象PCをexit nodeとして選択してから、そのPC経由で確認します。Rustを選んだ場合は必要になる可能性があるZigの配信先も含みます。Funnel公開前やUDPが使えない環境では `pending` が残る場合があります。接続の準備完了は `status.txt` の `status=ready` で確認してください。

接続してしばらくしてから中継先のHTTP（80番）への許可を求められた場合は、[SHを更新](#update)してください。`muse-v1.104.5-3` から、公衆Wi-Fiのログイン画面を探す通信と80番の事前確認を削除しました。更新中は旧版が動く時間があります。更新後も用途が分からない要求は承認を保留してください。

許可を見逃したら **Muse Web版** の「Settings → Permissions」で権限を見直します。Muse Bridgeで「この更新で通信確認を最初からやり直す」を選び、[下の手順](#update)でSHを更新します。すべての要求を一度に承認する機能はありません。

「DERPの自動測定先」は接続の中継候補を調べる範囲です。「自動」はPCと既知のMuse端末の中継地点を優先し、足りない分を東京・シカゴで補います。「手動」では地域や個別サーバーを選べます。「制限なし」は要求が多くなります。

`muse-v1.104.5-4` 以降、Muse専用のTailscaleサービスは外部への接続にIPv4を使います。DERPの事前確認ではIPv4に直接接続し、証明書をホスト名で検証します。DNS障害時にはSH生成時に選んだサーバーのIPv4だけで名前解決の復旧を試します。全候補が使えないと復旧が遅れるため、障害が続く場合は別の地域も選んでSHを再生成してください。

実際の中継や端末同士の直接接続、ファイル取得では一覧外への接続が発生することがあります。VM全体のIPv6設定やtailnet内の端末アドレスは変更しません。Tailscale SSHから起動したプログラムにはサービスのIPv6ソケット制限が引き継がれることがあります。

## インストールが繰り返されているか確認する

**Museアプリ** で `workspace/muse-hook-status/install.log` を開きます。直近120件の記録はUTCです。`status.txt` の確認時刻だけが毎分変わるのは正常です。

| 表示例 | 処理 |
| --- | --- |
| `app_verified_reused` / `app_verified_downloaded` | 公開資材を再利用 / 今回の処理で取得または分割取得を完了 |
| `snapshot_verified` | Desktop Commanderとnpm依存ファイルの保存用コピーが固定SHA-256に一致 |
| `prepare_runtime_restored` / `npm_runtime_reused` | 保存用コピーから復元 / 展開済みファイルを再利用。npmの再インストールは省略 |
| `npm_install_started` / `npm_install_complete` | npmのオフラインインストール開始 / 完了 |
| `snapshot_unverified` | 保存用コピーの検証失敗。次の環境再構築で公開資材からの再準備が必要になる場合があります |

公開資材と通信確認結果は `workspace/.muse-bridge/` に残ります。MCPの実行用ファイルはsystemdの隔離領域に置き、サービス登録を作り直す際にハッシュを確認します。既存の稼働中のサービスは停止せずに保存用コピーを作成します。Rustを以前から使っている場合、`rust_legacy_baseline` は現在の内容を今後の比較基準として記録したことを示します。

<a id="restart"></a>
## SSHやMCPが応答しないときに再起動する

### 自動復旧と切断の記録

更新後、同じ構成で一度 `status=ready` になると自動復旧が有効になります。ローカルの状態は約1分ごとに確認します。正常時はMCPのツール一覧とFunnelの外部HTTPS確認を約5分、exit node経由の通信確認を約15分空けます。異常を検出すると約1分ごとに再確認します。公開経路だけの障害は検出まで数分かかります。

Tailscaleのオフライン、ローカルAPIの無応答、Funnelの通信エラー（タイムアウト、接続失敗、HTTP 502〜504など）が3回続いたら、Muse専用のTailscaleサービスに再起動を要求します。SSHとMCPは一時的に切断されます。MCPアプリ本体やVM全体は自動再起動しません。

再起動後10分間は自動で再起動しません。自動復旧の試行は直近1時間で最大3回です。認証切れ、端末名の不一致、権限設定待ち、exit nodeの停止は自動再起動の対象外です。VMや定期実行が停止している間は監視できません。

**Museアプリ** で `workspace/muse-hook-status/connection.log` を開くと、UTCの時刻順に直近240件が表示されます。正常時は約15分ごと、異常時や状態の変化時はその都度記録します。原因を調べるときは、障害前の `ready` から復旧までの行を確認してください。SHや鍵を共有する必要はありません。

| 表示 | 読み方 |
| --- | --- |
| `gap_s` / `boot=changed` | 前回の監視からの秒数 / Linuxの起動識別子が変化。長い間隔だけではVM停止とフック停止を区別できません。 |
| `app=changed` / `daemon=changed` | MCPアプリ / Tailscaleの実行プロセスが交代 |
| `event=offline` / `local_api_unavailable` | Tailscaleがオフラインと報告 / ローカルAPIから状態を取得できない |
| `health=control`、`dns`、`relay` など | Tailscaleの警告を分類した手掛かり。原文や端末名は記録しません。 |
| `event=https_probe_failed` | 公開経路の確認に失敗。`curl=6` は名前解決、`7` は接続失敗、`28` は時間切れ、`35` はTLS接続エラー。`dns`、`tcp`、`tls`、`first`、`total` は開始から各段階までの秒数です。認証なしの確認では `http=401` が正常です。 |
| `action=request` → `event=auto_sent` → `action=recovered` | 自動復旧を決定 → 再起動要求を送信 → 再び `ready` を確認 |
| `auto_failed` / `auto_blocked` | 再起動要求の送信失敗 / サービスや実行設定の確認で停止 |
| `cooldown` / `hourly_limit` | 10分の待機中 / 直近1時間の試行上限に到達 |
| `manual_sent` / `self_recovered` | 手動再起動の送信 / 再起動要求なしで復旧 |

### 手動で再起動する

1. 作業を保存します。SSHとMCPは一時的に切断され、実行中のコマンドが終了することがあります。旧版を使っている場合は、初回だけ[SHを更新](#update)してください。
2. **Muse Bridge** の画面下部にある「接続が止まったときに再起動する」から `muse-restart.txt` を取得します。自分で作る場合は、同名のテキストファイルに半角小文字で `restart` とだけ書いて保存します。
3. **Museアプリ** で `workspace` 直下に `muse-restart.txt` をアップロードします。約1分ごとの定期実行でファイルが消え、再起動が1回だけ要求されます。`workspace/muse-hook-status/status.txt` の `checked_at` が更新され、`status=ready` に戻ったら再接続します。

対象はMuse Bridgeの接続サービスです。VM全体の再起動、Tailscaleの再認証、通信許可のリセットは行いません。定期実行自体が停止している場合はファイルを処理できません。

<a id="update"></a>
## 更新・再認証する

旧版からの初回更新や、exit node の有効・無効を切り替える更新では、Muse 側の Tailscale が自動で再起動し、SSH や MCP が一時的に切れることがあります。作業を保存してから更新し、`status=ready` に戻ったら再接続してください。

1. 前回と同じPC・同じユーザーで[最新版](https://github.com/oligamiq/muse-bridge/archive/refs/heads/main.zip)を展開し、[導入手順](muse-setup.md)の手順3で起動します。旧版からの更新でも設定フォルダの移動や改名は不要です。
2. 前回の設定が表示されることを確認します。登録済みなら認証キーは空欄、既存のWorkerを引き続き使う場合は「配備・更新する」をオフにします。**未登録・期限切れ・登録失敗の場合だけ**、新しい一回用キーを入力し「再認証」をオンにします。
3. Muse BridgeでSHを生成し、**Museアプリ** から `workspace` にアップロードして同名ファイルを置き換えます。登録プロンプトの再送や手動再起動は不要です。
4. **Muse Web版** に戻り、接続許可の要求が出たら内容を確認して必要な接続を許可します。次の定期実行後に `status.txt` の `checked_at` と `status` を確認します。

PCの `~/.muse-installer` には秘密を含む設定と各回のSHがあります。更新版のSHにもMCP用の鍵が含まれます。共有フォルダには置かないでください。Museの `workspace/.muse-tailscale` は登録状態の保存先です。これを失った場合は再認証が必要です。

## 一時停止・利用終了

- **自動実行だけ止める**：Muse Web版で `muse-hook-helper` を無効化します。すでに動いているサービスや外部公開は継続する場合があります。
- **外部からの接続を止める**：フックを無効化し、[Tailscaleの端末一覧](https://console.tailscale.com/admin/machines)で対象のMuse端末を確認して削除します。ほかのPCを削除しないでください。
- **連携も解除する**：ChatGPTから追加したプラグインを削除し、Cloudflareの専用WorkerとKV、GitHubの専用GitHub AppまたはOAuth Appを削除します。共有しているものは削除しないでください。
- **データの扱い**：必要な作業ファイルを先にバックアップします。SHやPCの設定を消しても、Muse側に導入したサービスやツールは自動削除されません。完全アンインストール機能はありません。

<a id="tested"></a>
## 確認できたことと未確認のこと

[生成したSHの組み合わせ試験と模擬している処理](muse-tests.md)

LinuxのChromeでSHの生成・設定復元・更新・再認証の入力手順を確認しました。GitHub Appの作成とCloudflare配備は模擬応答での試験です。Windows実機、新規アカウントでの配備、実際のChatGPT・SSHログイン、新版のMuseでの通信許可件数、Cargoビルド、VMリセット後の復旧は未確認です。1つの設定で管理できるMuse端末は1台です。

開発者向け：[Tailscaleフォーク](https://github.com/oligamiq/tailscale-muse) · [OAuthゲートウェイ](https://github.com/oligamiq/muse-oauth-gateway) · [実測記録](muse-network-notes.md)。生成試験は `node setup/test.js`、Linuxでのダミーテンプレート再生成は `bash setup/template.sh` です。
