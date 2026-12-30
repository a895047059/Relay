<p align="center">
  <img src="../Brand/Relay.png" width="100%" alt="Relay">
</p>

<p align="center"><a href="../../README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.es.md">Español</a> · <a href="README.pt-BR.md">Português</a> · <a href="README.fr.md">Français</a> · <strong>Deutsch</strong> · <a href="README.ru.md">Русский</a></p>

<p align="center">
  <strong>Lokale Shells und SSH-Sitzungen in einem nativen Mac-Terminal.</strong><br>
  Wechsle zwischen Hosts, verbinde dich nach einem Abbruch erneut mit deinem Build und sieh dir die erzeugten Dateien an.
</p>

<p align="center">
  <a href="https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg"><img src="../Brand/Download-de.png" height="46" alt="Für Mac laden (DMG)"></a>
</p>

<p align="center">
  macOS 14+ · Apple Silicon · <a href="https://github.com/a895047059/Relay/releases/tag/v1.8.10">v1.8.10</a> · <a href="https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg">Alternativer Download</a> · <a href="../../LICENSE">MIT</a>
</p>

https://github.com/user-attachments/assets/cfd2cdfa-1eba-4d87-a5ff-4f3d51419a73

<p align="center">
  <a href="https://github.com/a895047059/Relay/raw/refs/heads/main/Docs/Media/Relay.mp4">Demo herunterladen · 24 s · 1080p</a> · <a href="../Media/Relay.webp">Vorschau ohne Ton</a>
</p>

## Relay installieren

**[Für Mac laden · DMG](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg)** · [Alternativer Download](https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg) · [SHA-256](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg.sha256)

Öffne das Image und ziehe **Relay** in den Ordner **Programme**. Relay startet auf Englisch. Unter **⌘,** → **Language** kannst du zwischen zehn Sprachen wechseln, ohne deine Terminals zu schließen. Die Demo ist auf vereinfachtem Chinesisch.

> Die App ist lokal signiert und wurde von Apple nicht notarisiert. macOS kann das Öffnen blockieren.

<details>
<summary>SHA-256-Prüfsumme des Downloads vergleichen</summary>

```sh
shasum -a 256 ~/Downloads/Relay-1.8.10-arm64.dmg
```

```text
918441eb76ca07debedef5b301a1d6f3e3e43122de8728638d88896076f08350
```

</details>

## Von der lokalen Shell zum Build auf dem Server

1. **Lokal starten.** Öffne mit <kbd>⇧ ⌘ T</kbd> eine Login-Shell. Dein Mac steht immer ganz oben in der Seitenleiste.
2. **Per SSH verbinden.** Wähle mit <kbd>⌘ K</kbd> einen Host aus deiner SSH-Konfiguration oder füge einen hinzu. Prüfe bei der ersten Verbindung den Fingerabdruck des Hostschlüssels.
3. **Aufträge weiterlaufen lassen.** Starte den Auftrag auf dem Server in einer tmux- oder ZMX-Sitzung. Mit <kbd>⌘ 1</kbd> und <kbd>⌘ 2</kbd> wechselst du die Sitzung. Nach einem Verbindungsabbruch kannst du dich wieder anmelden, solange die Sitzung noch läuft.
4. **Dateien abrufen.** Klicke auf einen Pfad, um Bilder, PDFs oder statische HTML-Seiten vor dem Download anzusehen. Du kannst Dateien auch zwischen den beiden Bereichen ziehen. Der Dateizugriff auf dem Server erfordert Python 3.8 oder neuer und eine nicht interaktive SSH-Anmeldung.

[User guide (EN)](../Guide.md) · [详细使用指南（简体中文）](../Guide.zh-CN.md)

## Aus dem Quellcode bauen

macOS 14+ · Apple Silicon · Swift 6.2+ · Python 3

```sh
git clone https://github.com/a895047059/Relay.git
cd Relay
bash Scripts/community.sh
swift test --package-path .build/community -c release
open "dist/Relay Community.app"
```

Das Skript prüft die Prüfsummen der Abhängigkeiten und erstellt **Relay Community**. Diese Ausgabe liest deine SSH-Konfiguration und verwendet eine eigene App-ID, einen separaten Schlüsselbunddienst und einen eigenen Vorschaucache. Für Updates holst du den aktuellen Quellcode und führst das Skript erneut aus.

Gib bei Fehlermeldungen die Versionen von macOS und Relay sowie die Schritte zum Reproduzieren an. Entferne vorher Hostnamen, Adressen, Zugangsdaten und private Terminalausgaben.

[Issues](https://github.com/a895047059/Relay/issues) · [Pull requests](https://github.com/a895047059/Relay/pulls) · [MIT](../../LICENSE) · [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) · [ZMX](../../Resources/Zmx-LICENSE.txt) · [Sparkle](https://github.com/sparkle-project/Sparkle)
