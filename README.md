<p align="center">
  <img src="Docs/Brand/Relay.png" width="100%" alt="Relay">
</p>

<p align="center"><strong>English</strong> · <a href="Docs/Readme/README.zh-CN.md">简体中文</a> · <a href="Docs/Readme/README.zh-TW.md">繁體中文</a> · <a href="Docs/Readme/README.ja.md">日本語</a> · <a href="Docs/Readme/README.ko.md">한국어</a> · <a href="Docs/Readme/README.es.md">Español</a> · <a href="Docs/Readme/README.pt-BR.md">Português</a> · <a href="Docs/Readme/README.fr.md">Français</a> · <a href="Docs/Readme/README.de.md">Deutsch</a> · <a href="Docs/Readme/README.ru.md">Русский</a></p>

<p align="center">
  <strong>Local shells and SSH sessions in one native Mac terminal.</strong><br>
  Switch hosts, pick up a remote build after a disconnect, and preview the files it produced.
</p>

<p align="center">
  <a href="https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg"><img src="Docs/Brand/Download-en.png" height="46" alt="Download for Mac (DMG)"></a>
</p>

<p align="center">
  macOS 14+ · Apple Silicon · <a href="https://github.com/a895047059/Relay/releases/tag/v1.8.10">v1.8.10</a> · <a href="https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg">Download mirror</a> · <a href="LICENSE">MIT</a>
</p>

https://github.com/user-attachments/assets/cfd2cdfa-1eba-4d87-a5ff-4f3d51419a73

<p align="center">
  <a href="https://github.com/a895047059/Relay/raw/refs/heads/main/Docs/Media/Relay.mp4">Download demo · 24 s · 1080p</a> · <a href="Docs/Media/Relay.webp">Silent preview</a> · <a href="Docs/Tour/">Screenshot tour</a>
</p>

## Install Relay

**[Download for Mac · DMG](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg)** · [Download mirror](https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg) · [SHA-256](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg.sha256)

Open the disk image and drag **Relay** into **Applications**. Relay starts in English. Press **⌘,** and use **Language** to switch between 10 languages without closing your terminals. The demo is in Simplified Chinese.

> The app is locally signed but has not been notarized by Apple. macOS may block it from opening.

<details>
<summary>Check the download against this SHA-256 hash</summary>

```sh
shasum -a 256 ~/Downloads/Relay-1.8.10-arm64.dmg
```

```text
918441eb76ca07debedef5b301a1d6f3e3e43122de8728638d88896076f08350
```

</details>

## From a local shell to a remote build

1. **Start locally.** Press <kbd>⇧ ⌘ T</kbd> to open a login shell. Your Mac stays at the top of the sidebar.
2. **Connect over SSH.** Press <kbd>⌘ K</kbd>, choose a host from your SSH config or add one, then verify its fingerprint on first connection.
3. **Keep a job running.** Start it in a remote tmux or ZMX session. Press <kbd>⌘ 1</kbd> or <kbd>⌘ 2</kbd> to switch sessions. Relay can reattach as long as that session is still running.
4. **Bring the result home.** Click a file path to preview an image, PDF or static HTML page. Confirm the download or drag a file between the two panes. Remote file browsing requires Python 3.8+ and noninteractive SSH access.

[User guide (EN)](Docs/Guide.md) · [详细使用指南（简体中文）](Docs/Guide.zh-CN.md)

## Build from source

macOS 14+ · Apple Silicon · Swift 6.2+ · Python 3

```sh
git clone https://github.com/a895047059/Relay.git
cd Relay
bash Scripts/community.sh
swift test --package-path .build/community -c release
open "dist/Relay Community.app"
```

The script verifies dependency checksums and creates **Relay Community** with its own app identity, Keychain service and preview cache. It reads your SSH config. To update, pull the latest source and run the build script again.

Contributions are welcome. When reporting a problem, include the macOS and Relay versions and steps to reproduce it. Remove hostnames, addresses, credentials and private terminal output first.

[Issues](https://github.com/a895047059/Relay/issues) · [Pull requests](https://github.com/a895047059/Relay/pulls) · [MIT](LICENSE) · [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) · [ZMX](Resources/Zmx-LICENSE.txt) · [Sparkle](https://github.com/sparkle-project/Sparkle)
