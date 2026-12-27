# 合図のサーバー

アプリを開かなくても新着が届くように、画面に出ない合図を20分おきに送ります。合図を受けたアプリが、端末の中で WebClass を確認します。

サーバーが持つのは端末への宛先だけです。WebClass の ID、パスワード、課題やメッセージの内容は渡りません。

公開されているサーバーはありません。使いたい人が、自分のアカウントで作ります。

使うには、有料の Apple Developer Program、Cloudflare の無料アカウント、Node.js が必要です。GitHub のリリースから入れたアプリでは使えません。

## 準備

1. Apple の開発者サイトの「Keys」で、Apple Push Notifications service (APNs) を有効にした鍵を作り、`.p8` ファイルを保存します。
2. Cloudflare の無料アカウントを作り、次を実行します。鍵はダウンロードフォルダから探します。

   ```bash
   server/deploy.sh
   ```

   Cloudflare へのログインを求められたら、ブラウザで許可します。鍵と合言葉は Cloudflare に直接送られます。初めてのときは、Apple のチーム ID と、自分だけのアプリの ID を聞かれます。サーバーの場所と合言葉は、GitHub に送られない `Local.xcconfig` に入ります。

3. アプリをビルドして端末に入れ、設定の「通知」と「WebClass の自動ログイン」をオンにします。

`Local.xcconfig` の `PUSH_KEY` はアプリの中に入るので、このビルドは人に配らないでください。

## 確認

```bash
node --test
curl -X POST -H "Authorization: Bearer (PUSH_KEY の値)" https://webclass-signal.<アカウント名>.workers.dev/send
```

`[{"status":200,"reason":""}]` と返れば、Apple に届いています。
