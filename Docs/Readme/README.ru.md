<p align="center">
  <img src="../Brand/Relay.png" width="100%" alt="Relay">
</p>

<p align="center"><a href="../../README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.es.md">Español</a> · <a href="README.pt-BR.md">Português</a> · <a href="README.fr.md">Français</a> · <a href="README.de.md">Deutsch</a> · <strong>Русский</strong></p>

<p align="center">
  <strong>Локальные оболочки и сеансы SSH в одном терминале для Mac.</strong><br>
  Переключайтесь между серверами, возвращайтесь к сборке после обрыва связи и просматривайте готовые файлы.
</p>

<p align="center">
  <a href="https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg"><img src="../Brand/Download-ru.png" height="46" alt="Скачать для Mac (DMG)"></a>
</p>

<p align="center">
  macOS 14+ · Apple Silicon · <a href="https://github.com/a895047059/Relay/releases/tag/v1.8.10">v1.8.10</a> · <a href="https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg">Зеркало загрузки</a> · <a href="../../LICENSE">MIT</a>
</p>

https://github.com/user-attachments/assets/cfd2cdfa-1eba-4d87-a5ff-4f3d51419a73

<p align="center">
  <a href="https://github.com/a895047059/Relay/raw/refs/heads/main/Docs/Media/Relay.mp4">Скачать видео · 24 s · 1080p</a> · <a href="../Media/Relay.webp">Просмотр без звука</a>
</p>

## Установка Relay

**[Скачать для Mac · DMG](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg)** · [Зеркало загрузки](https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg) · [SHA-256](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg.sha256)

Откройте образ диска и перетащите **Relay** в папку «Программы». По умолчанию интерфейс на английском. Нажмите **⌘,** и выберите один из десяти языков в меню **Language**. Терминалы останутся подключёнными. Язык видео — упрощённый китайский.

> Приложение подписано локально и не прошло процедуру нотариального заверения Apple. macOS может заблокировать запуск.

<details>
<summary>Сверить контрольную сумму SHA-256</summary>

```sh
shasum -a 256 ~/Downloads/Relay-1.8.10-arm64.dmg
```

```text
918441eb76ca07debedef5b301a1d6f3e3e43122de8728638d88896076f08350
```

</details>

## От локальной оболочки до сборки на сервере

1. **Начните на Mac.** Нажмите <kbd>⇧ ⌘ T</kbd>, чтобы открыть оболочку входа. Ваш Mac всегда находится вверху боковой панели.
2. **Подключитесь по SSH.** Нажмите <kbd>⌘ K</kbd> и выберите сервер из конфигурации SSH или добавьте новый. При первом подключении проверьте отпечаток ключа сервера.
3. **Оставьте задачу работать.** Запустите её в сеансе tmux или ZMX на сервере. Переключайтесь между сеансами с помощью <kbd>⌘ 1</kbd> и <kbd>⌘ 2</kbd>. После обрыва связи можно вернуться к сеансу, пока он активен.
4. **Заберите файлы.** Нажмите на путь, чтобы просмотреть изображение, PDF или статическую HTML-страницу до подтверждения загрузки. Файлы можно перетаскивать между панелями. Для просмотра файлов на сервере нужны Python 3.8 или новее и неинтерактивный доступ по SSH.

[User guide (EN)](../Guide.md) · [详细使用指南（简体中文）](../Guide.zh-CN.md)

## Сборка из исходного кода

macOS 14+ · Apple Silicon · Swift 6.2+ · Python 3

```sh
git clone https://github.com/a895047059/Relay.git
cd Relay
bash Scripts/community.sh
swift test --package-path .build/community -c release
open "dist/Relay Community.app"
```

Скрипт сверяет контрольные суммы зависимостей и собирает **Relay Community**. Эта версия читает вашу конфигурацию SSH, но использует собственные идентификатор приложения, службу связки ключей и кеш предпросмотра. Для обновления получите свежий исходный код и повторите сборку.

В отчёте об ошибке укажите версии macOS и Relay и шаги для воспроизведения. Сначала удалите имена серверов, адреса, учётные данные и конфиденциальный вывод терминала.

[Issues](https://github.com/a895047059/Relay/issues) · [Pull requests](https://github.com/a895047059/Relay/pulls) · [MIT](../../LICENSE) · [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) · [ZMX](../../Resources/Zmx-LICENSE.txt) · [Sparkle](https://github.com/sparkle-project/Sparkle)
