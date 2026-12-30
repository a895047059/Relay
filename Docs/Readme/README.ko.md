<p align="center">
  <img src="../Brand/Relay.png" width="100%" alt="Relay">
</p>

<p align="center"><a href="../../README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <strong>한국어</strong> · <a href="README.es.md">Español</a> · <a href="README.pt-BR.md">Português</a> · <a href="README.fr.md">Français</a> · <a href="README.de.md">Deutsch</a> · <a href="README.ru.md">Русский</a></p>

<p align="center">
  <strong>하나의 Mac 네이티브 터미널에서 로컬 셸과 SSH 세션을 관리하세요.</strong><br>
  호스트를 전환하고, 연결이 끊긴 뒤에도 원격 빌드에 다시 접속해 결과 파일을 미리 볼 수 있습니다.
</p>

<p align="center">
  <a href="https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg"><img src="../Brand/Download-ko.png" height="46" alt="Mac용 다운로드 (DMG)"></a>
</p>

<p align="center">
  macOS 14+ · Apple Silicon · <a href="https://github.com/a895047059/Relay/releases/tag/v1.8.10">v1.8.10</a> · <a href="https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg">대체 다운로드</a> · <a href="../../LICENSE">MIT</a>
</p>

https://github.com/user-attachments/assets/cfd2cdfa-1eba-4d87-a5ff-4f3d51419a73

<p align="center">
  <a href="https://github.com/a895047059/Relay/raw/refs/heads/main/Docs/Media/Relay.mp4">데모 다운로드 · 24 s · 1080p</a> · <a href="../Media/Relay.webp">무음 미리보기</a>
</p>

## Relay 설치

**[Mac용 다운로드 · DMG](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg)** · [대체 다운로드](https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg) · [SHA-256](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg.sha256)

디스크 이미지를 열고 **Relay**를 응용 프로그램 폴더로 드래그하세요. 기본 언어는 영어입니다. **⌘,** 로 설정을 열고 **Language** 에서 한국어 등 10개 언어 중 하나를 선택하세요. 터미널 연결은 유지됩니다. 데모는 중국어 간체로 제공됩니다.

> 이 앱은 로컬에서 서명했으며 Apple 공증을 받지 않았습니다. macOS에서 실행을 차단할 수 있습니다.

<details>
<summary>다운로드한 파일의 SHA-256 해시 확인</summary>

```sh
shasum -a 256 ~/Downloads/Relay-1.8.10-arm64.dmg
```

```text
918441eb76ca07debedef5b301a1d6f3e3e43122de8728638d88896076f08350
```

</details>

## 로컬 셸에서 원격 빌드까지

1. **로컬에서 시작하기.** <kbd>⇧ ⌘ T</kbd>로 로그인 셸을 엽니다. 사용 중인 Mac은 항상 사이드바 맨 위에 표시됩니다.
2. **SSH로 연결하기.** <kbd>⌘ K</kbd>를 눌러 SSH 설정에 있는 호스트를 선택하거나 새로 추가하세요. 처음 연결할 때 호스트 키 지문을 확인하세요.
3. **작업 유지하기.** 원격 tmux 또는 ZMX 세션에서 작업을 시작하세요. <kbd>⌘ 1</kbd>과 <kbd>⌘ 2</kbd>로 세션을 전환할 수 있습니다. 연결이 끊겨도 원래 세션이 실행 중이면 다시 접속할 수 있습니다.
4. **파일 가져오기.** 경로를 클릭해 이미지, PDF, 정적 HTML을 미리 보고 다운로드를 확인하세요. 양쪽 패널 사이로 파일을 드래그할 수도 있습니다. 원격 파일 탐색에는 Python 3.8 이상과 비대화형 SSH 로그인이 필요합니다.

[User guide (EN)](../Guide.md) · [详细使用指南（简体中文）](../Guide.zh-CN.md)

## 소스에서 빌드하기

macOS 14+ · Apple Silicon · Swift 6.2+ · Python 3

```sh
git clone https://github.com/a895047059/Relay.git
cd Relay
bash Scripts/community.sh
swift test --package-path .build/community -c release
open "dist/Relay Community.app"
```

스크립트는 의존성 체크섬을 검증한 후 **Relay Community**를 빌드합니다. 앱 식별자, 키체인 서비스, 미리보기 캐시는 별도로 관리하며 로컬 SSH 설정을 읽습니다. 업데이트하려면 최신 소스를 받아 다시 빌드하세요.

문제 신고 시 macOS와 Relay 버전 및 재현 단계를 알려 주세요. 호스트 이름, 주소, 인증 정보와 비공개 터미널 출력은 먼저 삭제하세요.

[Issues](https://github.com/a895047059/Relay/issues) · [Pull requests](https://github.com/a895047059/Relay/pulls) · [MIT](../../LICENSE) · [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) · [ZMX](../../Resources/Zmx-LICENSE.txt) · [Sparkle](https://github.com/sparkle-project/Sparkle)
