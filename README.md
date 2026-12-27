# Muse Installer

手元のPCで設定し、Museに転送するファイルは `muse-hook-helper-v1.sh` 1本です。
SSH専用、tailnet内のMCP、ChatGPTからのOAuth接続を選べます。Museの永続フック、systemd、外部接続と公開機能の利用が許可されている環境で使用してください。

## 最短の手順

1. PCに [Node.js 24 LTS](https://nodejs.org/) と [Tailscale](https://tailscale.com/download) を導入し、Tailscaleにログインします。WindowsでもSH生成用のBashやWSLは不要です。
2. [ZIP](https://github.com/oligamiq/muse-installer/archive/refs/heads/main.zip) を展開し、そのフォルダで `node setup/start.js` を実行。表示された `http://127.0.0.1:…/#…` をPCのブラウザで開きます。URLはこのセッション専用です。作業後はCtrl+Cで終了します。
3. SSHだけなら「MCP」を外します。既存機器と重複しない端末名を選び、Tailscaleは「ブラウザで連携」のまま進めます。Tailscale SSHにはtailnetで接続元と対象ユーザーを許可するSSHルールが必要です。
4. 必要な機能を選び「設定を保存してSHを生成」。画面に表示されたPC側のファイルをMuseの `~/workspace/` 直下にアップロードします。SHをチャット本文や公開リポジトリに貼らないでください。
5. 「登録プロンプトをコピー」を押し、初回だけMuseに送信します。[プロンプト全文](docs/muse-hook-registration-prompt.md) も参照できます。60秒間隔の永続フックで、自動実行されます。既存の同じフックは重複登録しません。
6. Museの `~/workspace/muse-network.txt` と許可カードを照合し、接続先を確認して必要な通信を許可します。進捗は `~/workspace/muse-hook-status/status.txt`、直近20回の実行結果は `~/workspace/muse-hook-helper-v1-results.txt` です。`ready` の後も `egress` と `rust` は別に確認してください。

7. 初回のブラウザ連携では、Museの `~/workspace/muse-tailscale-login.txt` にあるURLを自分のブラウザで開き、端末名とtailnetを確認して承認します。URLをチャットに貼らないでください。ファイルは承認後のフックで削除されます。

## キーを入力せずにChatGPTと連携する

1. PCのTailscaleアプリにログインし、セットアップのDNSサフィックスを確認。MCPとFunnelを選びます。tailnetのHTTPSと対象端末のFunnel、Cloudflareの `workers.dev` を有効にしてください。
2. 「Workerを配備」を選び「Cloudflareに接続」。Wranglerのブラウザ認証を完了し、複数アカウントがあれば配備先を選んで再度接続します。
3. 「GitHubで作成を承認」を押し、個人アカウントで非公開GitHub Appを作成します。認証後にセットアップに戻り「連携を確認」。表示されたユーザーだけがログインできます。30分以内に生成してください。
4. 生成時にKVとWorkerを配備します（利用量に応じて課金あり）。MCP上流キーとCookie暗号鍵はPCで自動生成します。通常のSH更新では配備のチェックを外し、既存の設定を再利用します。GitHub Appの新規作成を繰り返す必要はありません。

**手持ちのキーを使う場合**：各サービスで個別に切り替えられます。Tailscaleは[再利用不可・非ephemeralのキー](https://login.tailscale.com/admin/settings/keys)、CloudflareはAccount IDとWorker・KV編集権限のあるAPIトークン、GitHubは表示されたURLを設定した[OAuth App](https://github.com/settings/applications/new)のClient ID・Secretとユーザー名を使います。MCPの鍵の手動指定は初回のみです。

## 機能ごとの準備

- **SSHだけ**：Cloudflare・GitHubは不要です。PCから `tailscale ssh root@端末名`（rootログインが許可されている場合）。MCP、Desktop Commander、npmパッケージを取得しません。
- **非公開MCP**：Tailscale HTTPSを有効にします。Serve経由の `https://端末名.tailnet名.ts.net/mcp` に接続し、`X-API-Key` にPC側の `settings.local.json` の `upstream` を指定できるクライアントを使用します。MCPにはファイル操作とコマンド実行の権限があります。
- **ChatGPT**：生成後に表示された `https://…workers.dev/mcp/sh` を登録しOAuthを選びます。Funnel URL自体も上流キーでインターネットから直接利用可能です。上流キーの取り扱いに注意してください。
- **Exit node**：既存のPCでexit nodeの広告を有効にし、管理画面で承認後に画面を再読込。自動検出できなければPCのTailscale IPv4と完全なDNS名を入力します。PCを起動しておいてください。MCPとSSHのBashにHTTP(S)プロキシを設定します。プロキシを無視するツールやUDPの通信は対象外です。VM全体のルートは変更しません。VM内の別プロセスもローカルプロキシを明示指定すると利用できます。
- **Rust**：取得にはexit nodeが必要です。Rust 1.88.0、Cargoと標準ライブラリ、必要ならZigを別ジョブで取得します。完了前でもMCPを使用できます。無効にしても既存のツールやデータは削除しません。

## 接続許可と地域

MuseのWeb版の Settings → Permissions → Manage permissions → Direct network protocols で、必要に応じて Other TCP connections と External DNS lookups を有効にします。Other UDP traffic は不要です。許可は利用者が決定します。

自動選択はPCと同名Muse端末の既知の中継地点を優先し、足りない分を東京・シカゴで補います。初回はMuseの所在地を推測できないため、手動で地域全体または個別サーバーを選べます。制限なしは大量の要求が発生し得ます。tailnet共通の設定は変更しません。

起動時に制御・認証と選択したDERPのIPv4候補を一覧化し、別ジョブで並行して接続確認します。443は証明書を検証し、80は対応ノードにTCP接続のみ行います。`ok` は接続成功、`pending` は未確認、`denied` はOSの権限エラーです。未確認分は次回以降に合計3回まで試行。許可の見逃しは「通信確認を最初からやり直す」を選んでSHを再生成します。Muse側が拒否を記憶している場合は先に権限を見直してください。

**これは許可カードを一枚に統合する機能ではありません。** Museが実際に表示する回数・時刻と、許可が保存されたかは取得できません。制御サーバーの複数IP、IPv6、他地域との実中継、Funnel、配布物の取得などで追加要求が発生します。自動測定先と実際の中継先は異なります。

## ファイルの場所と復旧

| 用途 | MCP | Muse・SSH（root） |
|---|---|---|
| プロジェクト | `/mnt/mcp/work` | `~/workspace/mcp/work`（Muse）、`/home/hatch/workspace/mcp/work`（SSH） |
| Cargoキャッシュ | `/mnt/mcp/rust/cargo` | `/home/hatch/workspace/mcp/rust/cargo` |

MCPは非rootです。HOMEと `/tmp` は一時的です。MCPの初期応答にも保存先を含めます。`setfacl` が利用できる場合、work直下に作る通常ファイルにはMCP用のアクセス権を継承させます。移動した既存ファイルや0600指定のアップロードはMCPが編集できない場合があります。端末のリセットをまたぐ保存はMuseのworkspaceの保持に依存します。

PC側の `~/.muse-installer` は設定・上流キーと各回の生成SHを含みます。共有フォルダや公開バックアップに置かないでください。更新時は同じPCで再生成し、SHだけを差し替えます。端末登録状態は `~/workspace/.muse-tailscale` に保存されます。通常更新時のSHはキーを含まないので、登録状態を失った場合は再認証が必要です。既存の別ビルダーの利用者は、元のキーと構成を保持するため、元の `generate_muse_hook_helper.sh` を利用してください。

| 症状 | 対処 |
|---|---|
| `helper_not_found` | ファイル名とworkspace直下への配置を確認 |
| `nonzero_exit` | 準備中も発生します。status.txtの `progress` を確認 |
| `browser_login_required` | Museの `workspace/muse-tailscale-login.txt` を開いて端末を承認 |
| `reauthentication_required` | ブラウザ連携に切り替えるか、新しい一回用キーと「再認証」を選び再生成。重複端末名に注意 |
| `identity_mismatch` | 保存したDNS名と現在の端末名を管理画面で確認。別の端末には自動で切り替えません |
| `exit_offline` / `exit_unavailable` | PCの起動・広告・承認と選択したIPとDNS名を確認 |
| `rust=pending` | `egress=ok` と取得完了を待つ |
| `unauthenticated_http=401` | 公開先が未認証要求を拒否したという正常な結果。OAuthログイン成功とは別です |

フックの無効化は定期実行を止めます。既に動作中のサービスや公開先は自動削除されません。停止が必要な場合はTailscaleで端末を無効化し、Cloudflare側で専用WorkerとKV、GitHub側でOAuth Appを削除してください。

## 検証範囲

GitHub Appの作成・Cloudflare配備・Tailscale承認URLの処理は模擬応答で検証。各サービスでの新規連携は未確認です。

Linux上のChromeでの生成、設定復元、実バイナリの閉域試験、Workerの認可・中継試験を実施。Windows実機、新版のMuse上での許可カード件数、実際のSSH・OAuthログイン、実機のCargoビルド、VMリセットは未確認です。SSH専用とMCPありの変更には新規の構成が必要です。複数VMの同時管理には対応していません。

開発者向け：`node setup/test.js`、Linuxでは `bash setup/template.sh` でダミー入力からテンプレートを再生成できます。[Worker](https://github.com/oligamiq/muse-oauth-gateway) と [Tailscale](https://github.com/oligamiq/tailscale-muse) のソースも公開しています。[通信環境メモ](docs/muse-network-notes.md)・[ライセンス](LICENSE)・[第三者資材](NOTICE) を参照してください。
