<p align="center">
  <img src="../Brand/Relay.png" width="100%" alt="Relay">
</p>

<p align="center"><a href="../../README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <strong>繁體中文</strong> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.es.md">Español</a> · <a href="README.pt-BR.md">Português</a> · <a href="README.fr.md">Français</a> · <a href="README.de.md">Deutsch</a> · <a href="README.ru.md">Русский</a></p>

<p align="center">
  <strong>在同一個原生 Mac 終端機中管理本機與 SSH 工作階段。</strong><br>
  切換主機、斷線後重新連上遠端的建置工作，還能直接預覽產生的檔案。
</p>

<p align="center">
  <a href="https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg"><img src="../Brand/Download-zh-TW.png" height="46" alt="下載 Mac 版 (DMG)"></a>
</p>

<p align="center">
  macOS 14+ · Apple Silicon · <a href="https://github.com/a895047059/Relay/releases/tag/v1.8.10">v1.8.10</a> · <a href="https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg">備用下載</a> · <a href="../../LICENSE">MIT</a>
</p>

https://github.com/user-attachments/assets/cfd2cdfa-1eba-4d87-a5ff-4f3d51419a73

<p align="center">
  <a href="https://github.com/a895047059/Relay/raw/refs/heads/main/Docs/Media/Relay.mp4">下載示範影片 · 24 s · 1080p</a> · <a href="../Media/Relay.webp">靜音預覽</a>
</p>

## 安裝 Relay

**[下載 Mac 版 · DMG](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg)** · [備用下載](https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg) · [SHA-256](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg.sha256)

打開磁碟映像檔，將 **Relay** 拖入「應用程式」。預設介面為英文。按 **⌘,** 開啟設定，在 **Language** 中選擇「繁體中文」等 10 種語言之一，切換時終端機會保持連線。示範影片為簡體中文。

> 應用程式採用本機簽章，尚未通過 Apple 公證，macOS 可能會阻止開啟。

<details>
<summary>比對安裝檔的 SHA-256 雜湊值</summary>

```sh
shasum -a 256 ~/Downloads/Relay-1.8.10-arm64.dmg
```

```text
918441eb76ca07debedef5b301a1d6f3e3e43122de8728638d88896076f08350
```

</details>

## 從本機終端機到遠端建置

1. **開啟本機終端機。** 按 <kbd>⇧ ⌘ T</kbd> 新增登入 Shell。本機群組會固定在側邊欄頂端。
2. **連線至主機。** 按 <kbd>⌘ K</kbd> 選取 SSH 設定中的主機，或手動新增。首次連線時請核對主機指紋。
3. **讓工作持續執行。** 在遠端 tmux 或 ZMX 工作階段中啟動工作。按 <kbd>⌘ 1</kbd> 或 <kbd>⌘ 2</kbd> 切換。只要原本的工作階段仍在執行，斷線後就能重新連上。
4. **取回檔案。** 按一下路徑即可預覽圖片、PDF 或靜態網頁，確認後下載，或在本機與遠端兩欄間拖放。瀏覽遠端檔案需要 Python 3.8 以上版本及非互動式 SSH 登入。

[User guide (EN)](../Guide.md) · [详细使用指南（简体中文）](../Guide.zh-CN.md)

## 從原始碼建置

macOS 14+ · Apple Silicon · Swift 6.2+ · Python 3

```sh
git clone https://github.com/a895047059/Relay.git
cd Relay
bash Scripts/community.sh
swift test --package-path .build/community -c release
open "dist/Relay Community.app"
```

指令稿會核對相依套件的校驗值並產生 **Relay Community**。社群版使用獨立的應用程式識別碼、鑰匙圈服務與預覽快取，會讀取本機 SSH 設定。更新時請取得最新原始碼並重新建置。

歡迎貢獻程式碼。回報問題時，請附上 macOS 和 Relay 版本與重現步驟，並先移除主機名稱、位址、登入憑證和私人終端機內容。

[Issues](https://github.com/a895047059/Relay/issues) · [Pull requests](https://github.com/a895047059/Relay/pulls) · [MIT](../../LICENSE) · [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) · [ZMX](../../Resources/Zmx-LICENSE.txt) · [Sparkle](https://github.com/sparkle-project/Sparkle)
