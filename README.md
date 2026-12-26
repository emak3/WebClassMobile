# WebClass Mobile(非公式)

学校の WebClass を iPhone と iPad で使いやすくするアプリです。SwiftUI で作られ、Liquid Glass に対応しています。

<img src="docs/today.png" width="240" alt="今日の授業と締切が近い課題"> <img src="docs/timetable.png" width="240" alt="週の時間割"> <img src="docs/tasks.png" width="240" alt="締切順の課題">

画像は架空のサンプルデータです。

> [!IMPORTANT]
> このアプリは非公式で、WebClass や UNIPROVE/AS の開発元、学校とは関係ありません。WebClass などの名称は各社の商標です。
> 課題の一覧には漏れや誤りの可能性があります。大切な締切は WebClass でも確認してください。学校の利用規約に従って使ってください。

## できること

- 時間割、課題の一覧、教材、レポートの提出、自習とテスト、メッセージ、お知らせ
- 出席、成績、授業予定、シラバス(UNIPROVE/AS の学務システム)
- Siri とショートカット
- 13種類のアプリアイコン(設定で選べます)

## 入れ方

iOS 26 以降と [AltStore Classic](https://altstore.io) が必要です。

1. AltStore の「Sources」で + を押し、次のアドレスを追加します。

   ```
   https://github.com/emak3/WebClassMobile/releases/latest/download/altstore.json
   ```

2. 「WebClass(非公式)」をインストールします。
3. アプリを開き、「ログイン」から学校の WebClass のアドレスを入力します。ブラウザで WebClass を開いたときのアドレスを貼り付けられます。

アカウントがなくても、「サンプルを見る」で画面を確認できます。

## プライバシーと安全性

- 学校のアドレスはソースに含まれていません。入力したものを端末にだけ保存します。
- 通信先は、入力した学校のサーバーと、教材などに埋め込まれたサイトです。開発者のサーバーはなく、利用状況の収集もしません。
- WebClass には学校のログインページから直接ログインします。アプリはそのパスワードを保存しません。
- 学務システムの自動ログインを選ぶと、ID とパスワードを iOS のキーチェーンに保存します。入力した接続先以外には送らず、iCloud やほかの端末にも渡りません。
- 時間割や成績などの保存データは、端末のロック中は読めない形で保存し、バックアップから除いています。ログアウトすると消えます。
- 学校のサーバーとの通信は https だけです。

弱点を見つけたときは [SECURITY.md](SECURITY.md) を読んでください。

## 開発

Xcode 27 以降で `WebClassMobile.xcodeproj` を開きます。外部のライブラリは使っていません。

```bash
scripts/build_ipa.sh
```

`main` に入れると GitHub Actions がビルドします。プロジェクトの `MARKETING_VERSION` を上げると、署名なしの ipa と AltStore 用のソースが自動でリリースされます。
