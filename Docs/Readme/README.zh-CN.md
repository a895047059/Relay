<p align="center">
  <img src="../Brand/Relay.png" width="100%" alt="Relay">
</p>

<p align="center"><a href="../../README.md">English</a> · <strong>简体中文</strong> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.es.md">Español</a> · <a href="README.pt-BR.md">Português</a> · <a href="README.fr.md">Français</a> · <a href="README.de.md">Deutsch</a> · <a href="README.ru.md">Русский</a></p>

<p align="center">
  <strong>在一个原生 Mac 终端里管理本机和 SSH 会话。</strong><br>
  切换主机，断线后接回远端构建，点开生成的文件就能预览。
</p>

<p align="center">
  <a href="https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg"><img src="../Brand/Download-zh-CN.png" height="46" alt="下载 Mac 版 (DMG)"></a>
</p>

<p align="center">
  macOS 14+ · Apple Silicon · <a href="https://github.com/a895047059/Relay/releases/tag/v1.8.10">v1.8.10</a> · <a href="https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg">备用下载</a> · <a href="../../LICENSE">MIT</a>
</p>

https://github.com/user-attachments/assets/cfd2cdfa-1eba-4d87-a5ff-4f3d51419a73

<p align="center">
  <a href="https://github.com/a895047059/Relay/raw/refs/heads/main/Docs/Media/Relay.mp4">下载演示视频 · 24 s · 1080p</a> · <a href="../Media/Relay.webp">静音预览</a> · <a href="../Tour/zh-CN.md">图文演示</a>
</p>

## 安装 Relay

**[下载 Mac 版 · DMG](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg)** · [备用下载](https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg) · [SHA-256](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg.sha256)

打开磁盘映像，将 **Relay** 拖入「应用程序」。首次启动默认使用英语。按 **⌘,** 打开设置，在 **Language** 中选择「简体中文」等 10 种语言之一，即时生效，终端保持连接。演示视频为简体中文。

> 应用使用本地签名，未经 Apple 公证，macOS 可能会阻止打开。

<details>
<summary>核对安装包的 SHA-256 校验值</summary>

```sh
shasum -a 256 ~/Downloads/Relay-1.8.10-arm64.dmg
```

```text
918441eb76ca07debedef5b301a1d6f3e3e43122de8728638d88896076f08350
```

</details>

## 从本机终端到远端构建

1. **打开本机终端。** 按 <kbd>⇧ ⌘ T</kbd> 新建登录 Shell。「本机」组始终排在侧栏顶部。
2. **连接服务器。** 按 <kbd>⌘ K</kbd> 选择 SSH 配置里的主机，也可以手动添加。首次连接请核对主机指纹。
3. **让任务继续运行。** 在远端 tmux 或 ZMX 会话里启动任务。按 <kbd>⌘ 1</kbd> 或 <kbd>⌘ 2</kbd> 切换会话。断线后，只要原会话还在运行，就可以重新接入。
4. **取回文件。** 点击路径预览图片、PDF 或静态网页，确认后下载，也可以在本机和远端两栏之间拖放。远端文件浏览需要 Python 3.8 或以上版本和免交互 SSH 登录。

[User guide (EN)](../Guide.md) · [详细使用指南（简体中文）](../Guide.zh-CN.md)

## 从源码构建

macOS 14+ · Apple Silicon · Swift 6.2+ · Python 3

```sh
git clone https://github.com/a895047059/Relay.git
cd Relay
bash Scripts/community.sh
swift test --package-path .build/community -c release
open "dist/Relay Community.app"
```

脚本校验依赖后生成 **Relay Community**。社区版使用独立的应用标识、钥匙串服务和预览缓存，会读取本机 SSH 配置。更新时拉取最新代码并重新运行构建脚本即可。

欢迎贡献代码。反馈问题时请提供 macOS 和 Relay 版本及复现步骤，先移除主机名、地址、凭据和私人终端内容。

[Issues](https://github.com/a895047059/Relay/issues) · [Pull requests](https://github.com/a895047059/Relay/pulls) · [MIT](../../LICENSE) · [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) · [ZMX](../../Resources/Zmx-LICENSE.txt) · [Sparkle](https://github.com/sparkle-project/Sparkle)
