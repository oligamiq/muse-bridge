# Muse Bridge

Muse Bridge は、ChatGPTや手元のPCからMuseの仮想マシンに接続するためのツールです。

たとえば、ChatGPTに「Museに置いた原稿を読んで、見出しの一覧を別のファイルに保存して」と頼めます。自分でPCからMuseに接続して、プログラムを実行することもできます。

このガイドでは、Muse Bridgeでファイルを1つ作り、Museに渡して、最初の作業ができるところまで確認します。**Museでコマンドを手入力する必要はありません。**

## 1. どこからMuseを使いますか？

| やりたいこと | このガイドで選ぶコース | 先に確認すること |
|---|---|---|
| ChatGPTにファイルの整理やプログラムの実行を頼みたい | **A：ChatGPT** | [ChatGPTのプラグイン画面](https://chatgpt.com/plugins)で独自のMCPサーバーを追加できること |
| 自分のPCのターミナルからMuseでコマンドを実行したい | **B：ターミナル** | TailscaleでMuseへのSSHログインが許可されていること |
| 手元のAIアプリから、インターネットに公開せずにMuseのファイルを扱いたい | **C：別のアプリ** | アプリがリモートMCPと `X-API-Key` という認証項目に対応していること |

MCPはAIアプリからファイル操作やコマンド実行を頼むための仕組みです。AとCは接続先の公開範囲が違います。どちらもBと併用できます。**Bだけで始めた後に同じ設定にMCPを追加することはできません。** 両方使う予定なら最初からAまたはCにBを追加してください。

> **Aを選ぶ前に**：インターネットから届く接続先を作ります。GitHubで本人確認をするほか、専用の鍵を持つ人は直接アクセスできます。ファイルの読み書きやコマンド実行ができるので、生成ファイルや鍵を他人に渡さないでください。

## 2. PCで準備するもの

- **全員**：[Node.js 24 LTS](https://nodejs.org/) と [Tailscale](https://tailscale.com/download)。公式の案内に従って準備し、PCでTailscaleにログインしてください。
- **Aだけ**：[Cloudflare](https://dash.cloudflare.com/) と [GitHubの個人アカウント](https://github.com/)。Cloudflareはプランと利用量によって料金が発生します。ChatGPTで使える機能は契約や組織の設定により異なります。
- **全員**：**MuseアプリとMuse Web版の両方**を用意し、同じ作業環境を開いてください。定期実行と外部への通信が許可されていることが必要です。Aでは外部公開の許可も確認してください。

| 操作する場所 | ここで行うこと |
|---|---|
| **Muse Bridge**（手順3で開くブラウザのタブ） | 使う機能を選び、SHファイルを生成する |
| **Muse Web版**（ブラウザの別のタブ） | Museの設定変更と接続許可。どちらもWeb版でのみ可能 |
| **Museアプリ** | ファイルのアップロードと差し替え。アップロードはアプリでのみ可能 |

**Museでライブラリをダウンロードしたい、またはRustのプログラムをビルドしたい場合**は、先に[ダウンロードとRustの準備](docs/muse-work.md#download)を確認してください。すでにあるファイルを読むだけなら次へ進めます。

## 3. PCのブラウザでMuse Bridgeを開く

[最新版のZIPをダウンロード](https://github.com/oligamiq/muse-bridge/archive/refs/heads/main.zip)して展開します。`muse-bridge-main` の中で `setup` と `docs` の両方が見えるフォルダを開いてください。`setup` の中には入りません。

| PC | このフォルダでコマンドを入力するには |
|---|---|
| Windows | エクスプローラー上部のアドレスバーをクリックし、`cmd` と入力して Enter |
| macOS | 「ターミナル」を開き、`cd` と半角スペースを入力。Finderから展開したフォルダをターミナルにドラッグして Return |
| Linux | ファイル管理画面の何もない場所を右クリックし「端末で開く」。項目がなければmacOSと同じように `cd` で移動 |

コマンドプロンプトまたはターミナルに次の1行を貼り付け、Enterを押します。

```text
node setup/start.js
```

`http://127.0.0.1:` から始まるURLを末尾までコピーし、**同じPC**のブラウザで開きます。「Muse Bridge のセットアップ」が表示されたら成功です。URLは共有せず、作業が終わるまでコマンドプロンプトまたはターミナルを開いておきます。

「Muse Bridge のセットアップ」と「Muse Web版」のタブを開いたまま進めます。手順6でMuseアプリに切り替えます。

## 4. Muse Bridgeで使い方を選ぶ

「1　機能と端末」で、端末名はほかの機器と重複しなければ `muse-mcp` のままで構いません。次の表で自分の列を上から確認します。

| 画面の項目 | A：ChatGPT | B：ターミナルだけ | C：別のアプリ |
|---|---|---|---|
| Tailscale SSH | Bも使うならオン | オン | Bも使うならオン |
| Desktop Commander MCP | オン | オフ | オン |
| Funnelでインターネット公開 | オン | オフ | オフ |

1. Muse Bridgeの「Tailscaleで一回用の認証キーを発行」を押すと、別のタブで[Tailscale管理画面](https://login.tailscale.com/admin/settings/keys)が開きます。PCのTailscaleアプリと同じアカウントか確認します。
2. **Generate auth key** で **Reusable** と **Ephemeral** を両方オフにして発行します。端末承認が必要な組織では管理者に事前承認済みのキーを依頼してください。
3. `tskey-auth-` から始まる文字列をコピーし、**Muse Bridgeのタブに戻って**「Tailscale認証キー」に貼り付けます。「MCPの鍵を自動生成せず、自分で指定する」はオフのままで構いません。
4. 「2　ネットワークと開発環境」では通常、Exit nodeは「使用しない」、Rustはオフ、中継地点を選ぶDERPは「自動」のままで進めます。
5. **A・C**は「tailnet DNSサフィックス」に `…ts.net` が入っていることを確認します。空欄ならPCのTailscaleに接続し「接続情報を再取得」を押します。[TailscaleのDNS画面](https://console.tailscale.com/admin/dns)で **HTTPS Certificates** が有効か確認してください。共有環境で無効なら管理者に相談してください。

**Aの人はここで[CloudflareとGitHubを接続](docs/muse-chatgpt.md#prepare)してから**次へ進みます。B・Cの人はそのまま次へ進んでください。

## 5. Muse BridgeでSHを生成し、Museに自動実行を登録する

1. **Muse Bridge** の「設定を保存してSHを生成」を押します。SHはMuseに実行してほしい作業をまとめたファイルです。PCで実行する必要はありません。
2. **Muse Web版** で **Settings → Permissions → Manage permissions → Direct network protocols** を開き、**Other TCP connections** と **External DNS lookups** が許可されているか確認します。
3. 初回は、Museの `workspace` に古い `muse-hook-helper-v1.sh` が残っていないことを確認します。**Muse Bridge** の「登録プロンプトをコピー」を押し、[登録用の文章](docs/muse-hook-registration-prompt.md)を確認して **Muse Web版のチャット** に送ります。**SHには秘密が含まれるため、中身をチャットに貼らないでください。**
4. Museから自動実行を有効にしたとの報告が届いたら、手順6へ進みます。この時点の `helper_not_found` はファイルの到着を待っている状態です。再登録は不要です。

すでに自動実行が有効な場合は、登録用の文章を送らずに[更新手順](docs/muse-help.md#update)に従ってください。

## 6. MuseアプリでSHをアップロードし、Muse Web版で接続を許可する

1. **Muse Bridge** の「登録」に戻り、先頭に表示されたSHの保存場所を確認します。
2. **Museアプリに切り替えます。** 作業用フォルダ `workspace` に `muse-hook-helper-v1.sh` だけをアップロードします。ファイルを選ぶとき、Windowsではファイル名欄に保存場所のパス全体を貼り付けられます。macOSでは `⌘ + Shift + G` を押してパスを入力します。ファイル名に `(1)` や `.txt` が付いていないことを確認します。

   ```text
   workspace/
   └── muse-hook-helper-v1.sh
   ```

3. **アップロードが終わったら、すぐにMuse Web版のタブに戻ります。** 次の定期実行（約1分ごと）で準備が始まります。接続許可の要求が出たら、Muse Bridgeの「登録」→「通信許可の候補一覧」と照合し、**Muse Web版**で必要な接続を許可します。用途が分からない要求は承認を保留してください。
4. **Museアプリ** で `workspace` → `muse-hook-status` → `status.txt` を開きます。**初回の準備は5〜10分が目安です。** 通信状況や接続許可待ちでさらに時間がかかることがあります。準備中は **Muse Web版** も確認し、必要な接続を許可してください。

**ChatGPTへの登録やSSH接続は、`status=ready` になるまで待ってください。** `status=downloading` で `reason=budget` と出た場合は、約1分ごとの定期実行で続きからダウンロードします。SHの再アップロードは不要です。[準備が進まないときの確認方法](docs/muse-help.md)

## 7. 最初の作業を試す

- **A**：[ChatGPTに接続先を登録して、ファイル一覧を頼む](docs/muse-chatgpt.md#connect)
- **B**：[PCからログインして、作業フォルダを開く](docs/muse-work.md#terminal)
- **C**：[手元のアプリに接続先と鍵を設定する](docs/muse-work.md#private)

接続先を登録したら、`node setup/start.js` を実行したコマンドプロンプトまたはターミナルに戻り、Ctrl+CでMuse Bridgeを終了できます。ダウンロード用に指定したPCは、通信中は起動したままにしてください。

## 使い始めてから

- [MuseとChatGPTで同じファイルを編集する・次回も使える場所に保存する](docs/muse-work.md#files)
- [SSHやMCPが応答しないときにファイルで再起動する](docs/muse-help.md#restart)
- [接続できない・許可を見逃した・更新したい・利用をやめたい](docs/muse-help.md)
- [確認できたことと未確認のこと](docs/muse-help.md#tested) · [通信環境の実測記録](docs/muse-network-notes.md)
- [ライセンス](LICENSE) · [第三者資材](NOTICE)
