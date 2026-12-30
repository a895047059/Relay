<p align="center">
  <img src="../Brand/Relay.png" width="100%" alt="Relay">
</p>

<p align="center"><a href="../../README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-TW.md">繁體中文</a> · <strong>日本語</strong> · <a href="README.ko.md">한국어</a> · <a href="README.es.md">Español</a> · <a href="README.pt-BR.md">Português</a> · <a href="README.fr.md">Français</a> · <a href="README.de.md">Deutsch</a> · <a href="README.ru.md">Русский</a></p>

<p align="center">
  <strong>ローカルシェルも SSH セッションも、Mac ネイティブのターミナルひとつで。</strong><br>
  ホストを切り替え、切断後もリモートのビルドに再接続。生成されたファイルもその場でプレビューできます。
</p>

<p align="center">
  <a href="https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg"><img src="../Brand/Download-ja.png" height="46" alt="Mac 版をダウンロード (DMG)"></a>
</p>

<p align="center">
  macOS 14+ · Apple Silicon · <a href="https://github.com/a895047059/Relay/releases/tag/v1.8.10">v1.8.10</a> · <a href="https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg">ミラーからダウンロード</a> · <a href="../../LICENSE">MIT</a>
</p>

https://github.com/user-attachments/assets/cfd2cdfa-1eba-4d87-a5ff-4f3d51419a73

<p align="center">
  <a href="https://github.com/a895047059/Relay/raw/refs/heads/main/Docs/Media/Relay.mp4">デモをダウンロード · 24 s · 1080p</a> · <a href="../Media/Relay.webp">音声なしで見る</a>
</p>

## Relay のインストール

**[Mac 版をダウンロード · DMG](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg)** · [ミラーからダウンロード](https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg) · [SHA-256](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg.sha256)

ディスクイメージを開き、**Relay** を「アプリケーション」にドラッグします。初期設定は英語です。**⌘,** で設定を開き、**Language** から日本語など10言語を選べます。ターミナルは接続されたままです。デモは簡体字中国語です。

> アプリはローカルで署名されていますが、Apple の公証は受けていません。macOS によって起動がブロックされる場合があります。

<details>
<summary>SHA-256 ハッシュを照合する</summary>

```sh
shasum -a 256 ~/Downloads/Relay-1.8.10-arm64.dmg
```

```text
918441eb76ca07debedef5b301a1d6f3e3e43122de8728638d88896076f08350
```

</details>

## ローカルでの作業からリモートビルドまで

1. **ローカルで始める。** <kbd>⇧ ⌘ T</kbd> でログインシェルを開きます。この Mac はサイドバーの先頭に表示されます。
2. **SSH で接続する。** <kbd>⌘ K</kbd> で SSH 設定からホストを選ぶか、新しく追加します。初回接続時にホスト鍵のフィンガープリントを確認してください。
3. **処理を続ける。** リモートの tmux または ZMX セッションでジョブを開始します。<kbd>⌘ 1</kbd> と <kbd>⌘ 2</kbd> でセッションを切り替えられます。切断後もセッションが残っていれば再接続できます。
4. **ファイルを取り込む。** パスをクリックして画像、PDF、静的な HTML をプレビューし、確認してからダウンロードします。左右のペイン間でドラッグもできます。リモートファイルの閲覧には Python 3.8 以上と非対話式の SSH 接続が必要です。

[User guide (EN)](../Guide.md) · [详细使用指南（简体中文）](../Guide.zh-CN.md)

## ソースからビルドする

macOS 14+ · Apple Silicon · Swift 6.2+ · Python 3

```sh
git clone https://github.com/a895047059/Relay.git
cd Relay
bash Scripts/community.sh
swift test --package-path .build/community -c release
open "dist/Relay Community.app"
```

スクリプトは依存関係のチェックサムを検証して **Relay Community** を作成します。アプリ ID、キーチェーンのサービス、プレビューキャッシュは独立しています。ローカルの SSH 設定を読み込みます。更新するには最新のソースを取得して再ビルドしてください。

不具合を報告する際は macOS と Relay のバージョン、再現手順を添えてください。ホスト名、アドレス、認証情報、非公開のターミナル出力は事前に削除してください。

[Issues](https://github.com/a895047059/Relay/issues) · [Pull requests](https://github.com/a895047059/Relay/pulls) · [MIT](../../LICENSE) · [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) · [ZMX](../../Resources/Zmx-LICENSE.txt) · [Sparkle](https://github.com/sparkle-project/Sparkle)
