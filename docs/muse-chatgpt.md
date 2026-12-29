# ChatGPTにMuseの作業を頼む

<a id="prepare"></a>
## ファイルを生成する前に：PCで接続の準備

最初に [ChatGPT Plugins](https://chatgpt.com/plugins) の「＋」に **Add custom MCP server** があるか確認します。項目が出ない場合は、利用中のアカウントや組織の制限を確認します。接続先を作るのはその後で構いません。

### 公開範囲を確認する

ChatGPTから届くように、Museにインターネットから接続できる入口を作ります。Tailscaleではこれを **Funnel** と呼びます。CloudflareがGitHubでの本人確認を担当します。FunnelのURLに専用の鍵を付けて直接アクセスすることもできるため、生成SHとPCの設定ファイルは秘密にしてください。

- [DNS](https://console.tailscale.com/admin/dns) → **HTTPS Certificates** でHTTPSを確認します。証明書を発行すると端末のDNS名が公開記録に残るため、端末名に個人情報を入れないでください。
- [Access controls](https://console.tailscale.com/admin/acls) で、Museに使うアカウントや端末にFunnelが許可されているか確認します。**Add Funnel to policy** は標準でほかのメンバーにも権限を与えます。共有環境では押さず、管理者に対象端末の許可を依頼してください。[公式の設定説明](https://tailscale.com/docs/features/tailscale-funnel)
- [Cloudflare](https://dash.cloudflare.com/) → **Workers & Pages** で、自分のアカウントに `…workers.dev` という名前があるか確認します。未設定なら[公式の案内](https://developers.cloudflare.com/workers/configuration/routing/workers-dev/)に従って設定します。独自ドメインの購入は不要です。

### Muse Bridgeの「3　Cloudflare と GitHub OAuth」

1. 「Workerを配備・更新する」をオンにします。Workerは接続を受け付ける小さなプログラム、KVは認証用の保存場所です。生成時に自分のCloudflareアカウントに作られます。
2. 「Wranglerで連携」のまま「Cloudflareに接続」を押します。Cloudflareの認証画面が開いたら、承認してMuse Bridgeのタブに戻ります。複数のアカウントが出たら配備先を選び、もう一度「Cloudflareに接続」を押します。`Homepage URL` と `Authorization callback URL` が出れば次へ進めます。
3. Muse Bridgeの「GitHubで作成を承認」を押し、GitHubで**自分の個人アカウント**を使って非公開アプリの作成を承認します。完了画面が出たらMuse Bridgeのタブに戻り、「連携を確認」を押します。
4. 「許可するユーザー」が自分のGitHubユーザー名か確認します。違う場合は生成を止めてください。合っていれば30分以内に[導入手順](muse-setup.md)の手順5へ戻り、SHを生成します。

手持ちの認証情報を使いたい場合だけ、Muse BridgeでCloudflareは「APIトークンを使う」（Account IDとWorker・KV編集権限）、GitHubは「OAuth Appのキーを入力」に切り替えます。[GitHub OAuth App](https://github.com/settings/applications/new)にMuse Bridgeで表示された2つのURLを設定し、Muse Bridgeに戻ってユーザー名、Client ID、Client Secretを入力します。

<a id="connect"></a>
## `status=ready` の後：ChatGPTで使う

**先にMuseアプリで `workspace` → `muse-hook-status` → `status.txt` を開き、`status=ready` を確認してください。** 初回は5〜10分が目安です。`status=downloading` の間は、GitHubの認証が終わってもChatGPTがツール一覧を取得できません。

すでに「接続できませんでした」「アプリを更新できませんでした。もう一度お試しください」と表示され、[ChatGPT Plugins](https://chatgpt.com/plugins) に作成したプラグインがある場合は、**`status=ready` になってから、そのプラグインの「ツールを更新」を押してください。** まずはプラグインを削除せず、再認証もせずに試せます。ツールが表示されたら手順4のインストールに進みます。

1. Muse Bridgeの「登録」から、**ChatGPT (OAuth)** の右にある `https://…workers.dev/mcp/sh` をコピーします。末尾の `/sh` も含めます。`…ts.net/mcp` や `127.0.0.1` はここでは使いません。
2. [ChatGPT Plugins](https://chatgpt.com/plugins) → **＋** → **Add custom MCP server** を選びます。名前は `Muse`、説明は「Museの作業フォルダを操作する」などと入力します。
3. **Connection** に先ほどの公開URLを入力し、認証は **OAuth** を選びます。警告を読み、内容に同意できる場合に **I understand and want to continue** → **Create as a plugin** と進みます。
4. GitHubの認証を求められたら、先ほど確認したアカウントで承認します。ファイル操作などのツールが表示されたら、内容を確認してプラグインをインストールします。
5. 新しいチャットで `@` を入力し、作成した `Muse` を選んで次を送ります。

> Museの `/mnt/mcp/work` にあるファイル名を一覧にしてください。ファイルの中身は読まず、作成・変更・削除もしないでください。

ツールが実行され、一覧または「空です」という結果が返れば接続成功です。以後、書き込みを頼むときは対象ファイルと操作内容を確認してから承認してください。

[OpenAI公式の接続手順](https://developers.openai.com/apps-sdk/deploy/connect-chatgpt/) · [接続できないとき](muse-help.md) · [ファイルの受け渡し](muse-work.md#files)
