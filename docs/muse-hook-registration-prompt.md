# Museへの初回登録

以下の枠内をMuse Web版のチャットに送信してください。URLから取得するのは公開ラッパーだけです。
有効化後、**Museアプリ**から `muse-hook-helper-v1.sh` を `workspace` 直下にアップロードし、**Muse Web版**に戻って接続許可の要求を確認してください。SHの中身はチャットに貼らないでください。

```text
次の手順で、私のMuse環境にBashの永続フックを1件登録してください。

目的：60秒ごとに私が配置する ~/workspace/muse-hook-helper-v1.sh を実行します。
このSHはsystemdを使い、私が選択した機能を起動・復旧します。選択肢には
Tailscale SSH、exit node経由のHTTPプロキシ、DynamicUserで動くDesktop Commander MCP、
FunnelによるMCPのインターネット公開、Rustの導入があります。MCPはコマンドを実行できます。
通信許可は私が判断します。権限や既存の設定を勝手に変更しないでください。
SHには認証情報が含まれます。秘密やSH本文を会話やログに出さないでください。
必要な確認ができない場合は作業を止め、理由を報告してください。

1. 同名フック、または同じSHを呼ぶ既存フックがあれば、無効なものも含めて
   重複登録や上書きをせず、IDと有効状態を報告して終了してください。
2. 次のURLから公開ラッパーをHTTPSで取得し、取得したファイルのSHA-256を確認してください。
   https://raw.githubusercontent.com/oligamiq/tailscale-muse/ba4f61a4243c62ea07498a502b1e08a2c6eb55f8/hooks/muse-hook-helper.sh
   SHA-256: fa1526e267a374d48e96011b868a59f85d26b2a28b8823274403c0c6e38888bf
   取得不可、検証不可、不一致の場合は登録せずに終了してください。
3. ラッパー全文を確認し、検証した内容を変更せずにMuseのフック登録機能で登録してください。
   URLからの取得は今回だけです。定期実行時は登録済みの内容を使用してください。
   id: muse-hook-helper
   poll_interval_secs: 60
   script_timeout_secs: 30
   delivery: {"surface":"main"}
   prompt: "None."
   enabled: false
4. 登録されたスクリプトが取得した内容と一致することを確認し、dry-runを2回実行。
   どちらもsilentが1回、dry_run=trueであることを確認してください。
   確認できない場合は無効のまま終了してください。
5. 問題なければ有効化してください。SHを手動実行せず、最初の定期実行を
   ~/hooks/logs/muse-hook-helper.jsonl で確認してください。
   SH未配置時のhelper_not_foundは配置待ちです。
6. 取得・検証・登録・dry-run・有効化の結果、初回実行のstatusとdetailを報告してください。
   初回実行を確認できなければ「未確認」としてください。ログ本文は不要です。
```

`silent` はフックが応答したことを示します。サービスの起動状況は
`~/workspace/muse-hook-status/status.txt` で確認できます。
