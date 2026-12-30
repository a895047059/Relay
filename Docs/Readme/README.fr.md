<p align="center">
  <img src="../Brand/Relay.png" width="100%" alt="Relay">
</p>

<p align="center"><a href="../../README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.es.md">Español</a> · <a href="README.pt-BR.md">Português</a> · <strong>Français</strong> · <a href="README.de.md">Deutsch</a> · <a href="README.ru.md">Русский</a></p>

<p align="center">
  <strong>Vos shells locaux et vos sessions SSH dans un terminal natif pour Mac.</strong><br>
  Passez d’un serveur à l’autre, retrouvez une compilation après une coupure et prévisualisez les fichiers produits.
</p>

<p align="center">
  <a href="https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg"><img src="../Brand/Download-fr.png" height="46" alt="Télécharger pour Mac (DMG)"></a>
</p>

<p align="center">
  macOS 14+ · Apple Silicon · <a href="https://github.com/a895047059/Relay/releases/tag/v1.8.10">v1.8.10</a> · <a href="https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg">Téléchargement alternatif</a> · <a href="../../LICENSE">MIT</a>
</p>

https://github.com/user-attachments/assets/cfd2cdfa-1eba-4d87-a5ff-4f3d51419a73

<p align="center">
  <a href="https://github.com/a895047059/Relay/raw/refs/heads/main/Docs/Media/Relay.mp4">Télécharger la démo · 24 s · 1080p</a> · <a href="../Media/Relay.webp">Aperçu sans son</a>
</p>

## Installer Relay

**[Télécharger pour Mac · DMG](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg)** · [Téléchargement alternatif](https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg) · [SHA-256](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg.sha256)

Ouvrez l’image disque et faites glisser **Relay** dans **Applications**. Relay démarre en anglais. Appuyez sur **⌘,** et choisissez l’une des dix langues dans **Language** sans fermer vos terminaux. La démo est en chinois simplifié.

> L’application est signée localement et n’a pas été notariée par Apple. macOS peut en bloquer l’ouverture.

<details>
<summary>Vérifier l’empreinte SHA-256 du fichier téléchargé</summary>

```sh
shasum -a 256 ~/Downloads/Relay-1.8.10-arm64.dmg
```

```text
918441eb76ca07debedef5b301a1d6f3e3e43122de8728638d88896076f08350
```

</details>

## Du terminal local à la compilation à distance

1. **Commencez sur votre Mac.** Appuyez sur <kbd>⇧ ⌘ T</kbd> pour ouvrir un shell de connexion. Votre Mac reste en tête de la barre latérale.
2. **Connectez-vous en SSH.** Avec <kbd>⌘ K</kbd>, choisissez un hôte dans votre configuration SSH ou ajoutez-en un. Vérifiez l’empreinte de la clé de l’hôte à la première connexion.
3. **Laissez la tâche tourner.** Lancez-la dans une session tmux ou ZMX distante. Passez d’une session à l’autre avec <kbd>⌘ 1</kbd> et <kbd>⌘ 2</kbd>. Après une coupure, vous pouvez rejoindre la session tant qu’elle existe.
4. **Récupérez les fichiers.** Cliquez sur un chemin pour prévisualiser une image, un PDF ou une page HTML statique avant de confirmer le téléchargement. Vous pouvez aussi faire glisser les fichiers entre les deux volets. L’exploration à distance nécessite Python 3.8 ou une version ultérieure et un accès SSH non interactif.

[User guide (EN)](../Guide.md) · [详细使用指南（简体中文）](../Guide.zh-CN.md)

## Compiler à partir des sources

macOS 14+ · Apple Silicon · Swift 6.2+ · Python 3

```sh
git clone https://github.com/a895047059/Relay.git
cd Relay
bash Scripts/community.sh
swift test --package-path .build/community -c release
open "dist/Relay Community.app"
```

Le script vérifie les sommes de contrôle des dépendances et crée **Relay Community**. Cette édition lit votre configuration SSH et dispose de son propre identifiant, de son propre service de trousseau et de son propre cache d’aperçus. Pour la mettre à jour, récupérez les dernières sources et relancez la compilation.

Pour signaler un problème, précisez les versions de macOS et de Relay et les étapes pour le reproduire. Supprimez les noms d’hôte, adresses, identifiants et données privées du terminal.

[Issues](https://github.com/a895047059/Relay/issues) · [Pull requests](https://github.com/a895047059/Relay/pulls) · [MIT](../../LICENSE) · [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) · [ZMX](../../Resources/Zmx-LICENSE.txt) · [Sparkle](https://github.com/sparkle-project/Sparkle)
