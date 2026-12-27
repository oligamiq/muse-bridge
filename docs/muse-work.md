# Museで作業する

<a id="terminal"></a>
## PCからログインして作業する

PCのTailscaleを接続した状態で、Muse Bridgeの「登録」に表示された `tailscale ssh` で始まる行をコピーします。Windowsではコマンドプロンプト、macOS・Linuxではターミナルを新しく開き、貼り付けて実行します。端末名を変更していない場合の例です。

```text
tailscale ssh root@muse-mcp
```

`root` はMuseの管理者です。接続先の名前を確認してから進んでください。ログイン後、以下の2行で作業フォルダに移動し、現在地を確認できます。

```sh
cd /home/hatch/workspace/mcp/work
pwd
```

`/home/hatch/workspace/mcp/work` と表示されたら、ここで作業できます。終わったら `exit` でPCに戻ります。

アクセスを拒否された場合は、[Tailscaleの端末一覧](https://console.tailscale.com/admin/machines)で対象がオンラインか確認します。オンラインでも、PCから対象への通信とSSHでの `root` ログインの両方が許可されている必要があります。[Tailscale SSHの公式説明](https://tailscale.com/docs/features/tailscale-ssh)

<a id="private"></a>
## 手元のAIアプリから使う

PCをMuseと同じTailscaleネットワークに接続します。アプリでリモートMCPサーバーを追加し、次のように設定します。

| アプリの入力欄 | 入れるもの |
|---|---|
| URL | Muse Bridgeの「登録」→「非公開MCP」にある `https://…ts.net/mcp` |
| HTTPヘッダーの名前 | `X-API-Key` |
| HTTPヘッダーの値 | PCの設定ファイルの `upstream` の値だけ。両側の `"` は除く |

設定ファイルはWindowsでは `%USERPROFILE%\.muse-installer\settings.local.json`、macOS・Linuxでは `~/.muse-installer/settings.local.json` です。ほかの秘密も含むので、ファイル全体をアプリやチャットに渡さないでください。ヘッダーを指定できないアプリではこの方式を使えません。

アプリから「`/mnt/mcp/work` のファイル名だけを表示して」と頼み、ツールの実行結果を確認します。

<a id="files"></a>
## MuseとAIで同じファイルを編集する

たとえば、Museにある `memo.txt` の要約を作りたい場合、次の3つは同じフォルダです。コピーを何度も往復させる必要はありません。

| どこから見るか | 作業フォルダ |
|---|---|
| Museアプリのファイル画面 | `workspace` → `mcp` → `work` |
| ChatGPT・別のAIアプリ | `/mnt/mcp/work` |
| PCからSSHでログインした後 | `/home/hatch/workspace/mcp/work` |

1. Museアプリから `workspace/mcp/work` に `memo.txt` をアップロードします。**セットアップ用のSHはここに置きません。**
2. AIに「`/mnt/mcp/work/memo.txt` を要約し、元のファイルは変更せず、同じ場所に `summary.txt` として保存して」と頼みます。
3. Museアプリで同じフォルダを開き直し、`summary.txt` があるか確認します。

AIは管理者権限を持たないため、管理者だけが読めるファイルは開けません。フォルダ全体を公開せず、渡したいファイルだけの権限を確認してください。次回も使うファイルは `work` に保存します。`/tmp` やAIのホームは一時的です。Museが `workspace` を保持しない場合に備え、大切な成果物は別途バックアップしてください。

<a id="download"></a>
## プログラムに必要なライブラリを取得する

例：Museで実行するプログラムに必要なパッケージを、Cargoやnpmで取得したい場合です。取得先への通信が許可されていることを確認してください。**通常のファイル操作やChatGPTとの接続だけなら、この設定は不要です。**

この機能は、自分が管理するPCを通信の中継に使います。画面上の名前は **Exit node** です。通信先からはそのPCの回線からのアクセスに見えます。通信中はPCを起動し、スリープさせないでください。

1. 中継に使うPCで、Windows・macOSならTailscaleの **Exit Node → Run Exit Node** を選びます。Linuxでは転送設定が必要なので、[公式のOS別手順](https://tailscale.com/docs/features/exit-nodes/configure)を確認してください。
2. [Machines](https://console.tailscale.com/admin/machines) でそのPCのメニューから **Edit exit node → Allow exit node routing → Save** を選びます。ほかの機器にも影響する設定なので、共有環境では管理者に確認してください。
3. [導入手順](muse-setup.md)の手順3でMuse Bridgeを開きます。すでに開いていたら、入力中の内容が消えることに注意して再読み込みします。「2　ネットワークと開発環境」→「Exit node」でそのPCの名前と `online` を確認して選びます。見つからない場合は「手動入力」で、そのPCのTailscale IPv4と完全なDNS名を入力します。
4. SHを生成・配置した後、`status.txt` の `egress=ok` が接続確認成功の目印です。個々の配布サイトへの接続可否は別に確認が必要です。

対象はMCPから起動したコマンドとSSHのBashで、HTTP(S)プロキシ設定に対応するものです。Muse全体の通信経路は変更しません。UDPやプロキシ設定を無視するアプリには使えません。VM内のほかのプロセスもローカルプロキシを明示指定すれば利用できます。

## Rustのプログラムをビルドする

上の手順3でPCを選んだ後、同じ画面で「Rust 1.88.0・Cargoを導入する」にチェックしてからSHを生成します。すでに導入済みの環境では[設定変更](muse-help.md#update)の手順で更新できます。

`status=ready` でも `rust=pending` の間は準備中です。`rust=installed` になったら、新しいSSH接続で `cargo --version` を実行するか、AIに「MuseでCargoのバージョンを確認して」と頼みます。プロジェクトは上記の `work` に置きます。MCP用のCargoキャッシュは `/mnt/mcp/rust/cargo` に保存されます。

[導入手順に戻る](muse-setup.md) · [困ったとき](muse-help.md)
