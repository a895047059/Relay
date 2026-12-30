<p align="center">
  <img src="../Brand/Relay.png" width="100%" alt="Relay">
</p>

<p align="center"><a href="../../README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ko.md">한국어</a> · <a href="README.es.md">Español</a> · <strong>Português</strong> · <a href="README.fr.md">Français</a> · <a href="README.de.md">Deutsch</a> · <a href="README.ru.md">Русский</a></p>

<p align="center">
  <strong>Seus shells locais e sessões SSH em um terminal nativo para Mac.</strong><br>
  Alterne entre máquinas, reconecte-se a uma compilação remota e confira os arquivos gerados.
</p>

<p align="center">
  <a href="https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg"><img src="../Brand/Download-pt-BR.png" height="46" alt="Baixar para Mac (DMG)"></a>
</p>

<p align="center">
  macOS 14+ · Apple Silicon · <a href="https://github.com/a895047059/Relay/releases/tag/v1.8.10">v1.8.10</a> · <a href="https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg">Download alternativo</a> · <a href="../../LICENSE">MIT</a>
</p>

https://github.com/user-attachments/assets/cfd2cdfa-1eba-4d87-a5ff-4f3d51419a73

<p align="center">
  <a href="https://github.com/a895047059/Relay/raw/refs/heads/main/Docs/Media/Relay.mp4">Baixar demonstração · 24 s · 1080p</a> · <a href="../Media/Relay.webp">Prévia sem som</a>
</p>

## Instalar o Relay

**[Baixar para Mac · DMG](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg)** · [Download alternativo](https://relay.resourse.cn/update/Relay-1.8.10-arm64.dmg) · [SHA-256](https://github.com/a895047059/Relay/releases/download/v1.8.10/Relay-1.8.10-arm64.dmg.sha256)

Abra a imagem de disco e arraste o **Relay** para **Aplicativos**. O idioma inicial é o inglês. Pressione **⌘,** e escolha um dos dez idiomas em **Language** sem fechar os terminais. O vídeo está em chinês simplificado.

> O aplicativo foi assinado localmente e não foi notarizado pela Apple. O macOS pode bloquear sua execução.

<details>
<summary>Conferir o hash SHA-256 do arquivo baixado</summary>

```sh
shasum -a 256 ~/Downloads/Relay-1.8.10-arm64.dmg
```

```text
918441eb76ca07debedef5b301a1d6f3e3e43122de8728638d88896076f08350
```

</details>

## Do terminal local à compilação remota

1. **Comece no Mac.** Pressione <kbd>⇧ ⌘ T</kbd> para abrir um shell de login. O Mac fica sempre no topo da barra lateral.
2. **Conecte-se via SSH.** Pressione <kbd>⌘ K</kbd> para escolher um servidor da configuração SSH ou adicionar outro. Confira a impressão digital da chave do servidor na primeira conexão.
3. **Mantenha a tarefa em execução.** Inicie a tarefa em uma sessão remota do tmux ou ZMX. Use <kbd>⌘ 1</kbd> e <kbd>⌘ 2</kbd> para alternar entre sessões. Se a conexão cair, você poderá voltar à sessão enquanto ela estiver ativa.
4. **Traga os arquivos para o Mac.** Clique em um caminho para visualizar imagens, PDFs ou páginas HTML estáticas antes de confirmar o download. Você também pode arrastar arquivos entre os painéis. A navegação remota requer Python 3.8 ou posterior e acesso SSH não interativo.

[User guide (EN)](../Guide.md) · [详细使用指南（简体中文）](../Guide.zh-CN.md)

## Compilar a partir do código-fonte

macOS 14+ · Apple Silicon · Swift 6.2+ · Python 3

```sh
git clone https://github.com/a895047059/Relay.git
cd Relay
bash Scripts/community.sh
swift test --package-path .build/community -c release
open "dist/Relay Community.app"
```

O script verifica as somas de verificação das dependências e gera o **Relay Community**. Essa edição lê sua configuração SSH e usa um identificador de aplicativo, um serviço de chaves e um cache de prévias próprios. Para atualizar, baixe o código mais recente e compile novamente.

Ao relatar um problema, informe as versões do macOS e do Relay e os passos para reproduzi-lo. Remova nomes de servidores, endereços, credenciais e dados privados do terminal.

[Issues](https://github.com/a895047059/Relay/issues) · [Pull requests](https://github.com/a895047059/Relay/pulls) · [MIT](../../LICENSE) · [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) · [ZMX](../../Resources/Zmx-LICENSE.txt) · [Sparkle](https://github.com/sparkle-project/Sparkle)
