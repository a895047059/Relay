<p align="center">
  <img src="../Brand/Relay.png" width="100%" alt="Relay">
</p>

<p align="center"><a href="../../README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <strong>Español</strong> · <a href="README.pt-BR.md">Português</a> · <a href="README.fr.md">Français</a> · <a href="README.de.md">Deutsch</a> · <a href="README.ru.md">Русский</a></p>

<p align="center">
  <strong>Tus shells locales y sesiones SSH en un terminal nativo para Mac.</strong><br>
  Cambia de equipo, vuelve a conectarte a una compilación remota y revisa los archivos generados.
</p>

<p align="center">
  <a href="https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg"><img src="../Brand/Download-es.png" height="46" alt="Descargar para Mac (DMG)"></a>
</p>

<p align="center">
  macOS 14+ · Apple Silicon · <a href="https://github.com/a895047059/Relay/releases/tag/v1.8.10">v1.8.10</a> · <a href="https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg">Descarga alternativa</a> · <a href="../../LICENSE">MIT</a>
</p>

https://github.com/user-attachments/assets/cfd2cdfa-1eba-4d87-a5ff-4f3d51419a73

<p align="center">
  <a href="https://github.com/a895047059/Relay/raw/refs/heads/main/Docs/Media/Relay.mp4">Descargar el vídeo · 24 s · 1080p</a> · <a href="../Media/Relay.webp">Vista previa sin sonido</a>
</p>

## Instalar Relay

**[Descargar para Mac · DMG](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg)** · [Descarga alternativa](https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg) · [SHA-256](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg.sha256)

Abre la imagen de disco y arrastra **Relay** a **Aplicaciones**. Relay se inicia en inglés. Pulsa **⌘,** y elige uno de los diez idiomas en **Language** sin cerrar los terminales. El vídeo está en chino simplificado.

> La app tiene una firma local y no está notarizada por Apple. Es posible que macOS bloquee su apertura.

<details>
<summary>Comprobar el hash SHA-256 de la descarga</summary>

```sh
shasum -a 256 ~/Downloads/Relay-1.8.10-arm64.dmg
```

```text
918441eb76ca07debedef5b301a1d6f3e3e43122de8728638d88896076f08350
```

</details>

## Del terminal local a la compilación remota

1. **Empieza en tu Mac.** Pulsa <kbd>⇧ ⌘ T</kbd> para abrir una shell de inicio de sesión. Tu Mac siempre aparece arriba en la barra lateral.
2. **Conecta por SSH.** Pulsa <kbd>⌘ K</kbd> para elegir un equipo de tu configuración SSH o añadir uno. Comprueba la huella de la clave del servidor en la primera conexión.
3. **Mantén la tarea en marcha.** Iníciala en una sesión remota de tmux o ZMX. Cambia de sesión con <kbd>⌘ 1</kbd> y <kbd>⌘ 2</kbd>. Si se corta la conexión, podrás volver a la sesión mientras siga activa.
4. **Recupera los archivos.** Haz clic en una ruta para ver imágenes, PDF o páginas HTML estáticas antes de confirmar la descarga. También puedes arrastrar archivos entre los dos paneles. Para explorar archivos remotos necesitas Python 3.8 o posterior y acceso SSH no interactivo.

[User guide (EN)](../Guide.md) · [详细使用指南（简体中文）](../Guide.zh-CN.md)

## Compilar desde el código fuente

macOS 14+ · Apple Silicon · Swift 6.2+ · Python 3

```sh
git clone https://github.com/a895047059/Relay.git
cd Relay
bash Scripts/community.sh
swift test --package-path .build/community -c release
open "dist/Relay Community.app"
```

El script verifica las sumas de comprobación de las dependencias y crea **Relay Community**. Esta edición tiene su propio identificador, servicio de llavero y caché de vistas previas. Lee tu configuración SSH. Para actualizarla, descarga el código más reciente y vuelve a compilar.

Para informar de un problema, indica las versiones de macOS y Relay y los pasos para reproducirlo. Elimina los nombres de los equipos, las direcciones, las credenciales y cualquier dato privado del terminal.

[Issues](https://github.com/a895047059/Relay/issues) · [Pull requests](https://github.com/a895047059/Relay/pulls) · [MIT](../../LICENSE) · [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) · [ZMX](../../Resources/Zmx-LICENSE.txt) · [Sparkle](https://github.com/sparkle-project/Sparkle)
