# 服务器上生成的图，在 Mac 终端里点开看

[English](README.md) · [下载 Relay](https://github.com/a895047059/Relay/releases/latest) · [下载 24 秒视频](https://github.com/a895047059/Relay/raw/refs/heads/main/Docs/Tour/Relay-Tour.mp4)

远端刚导出三张封面。想看横版的标题有没有被裁掉？在 Relay 的 SSH 输出里点一下 `~/Orbit/dist/orbit.png`，就能看到成图。

[![从终端里的路径打开横版封面，再返回双栏文件目录](Quicklook.webp)](Relay-Tour.mp4)

## 7 个会话，放在一个侧栏里

Mac mini 在导出封面，Linux 在跑文档站，本机还有一轮测试。看左侧就知道哪些任务还在运行，哪些已经完成、等着查看。点会话名，就能回到对应的终端。

![本机和两台远端主机共七个会话，右侧显示两轮对话和三种尺寸的导出结果](Workspace.png)

网络断开后，只要远端的 tmux 或 ZMX 会话还在，就能接着上次的工作继续。

## 先看效果，再决定保存哪一份

点开图片、PDF 或静态网页，Relay 会将预览文件放进临时缓存。预览网页时，脚本和外部资源会被禁用。

![在刚才的终端上方预览 Orbit 横版封面，侧栏和输入框仍然可见](Preview.png)

## 需要原图，拖到访达

左边是本机的下载目录，右边是远端的导出目录。文件可以在两栏之间互拖，也可以直接从远端拖到访达。下载整个文件夹时，Relay 会将它打包成 ZIP。

![本机下载目录和远端导出目录并排显示，包含图片、PDF 和静态网页](Transfer.png)

[安装与源码构建](../Readme/README.zh-CN.md) · [MIT 开源许可](../../LICENSE)

适用于搭载 Apple Silicon 的 Mac，要求 macOS 14 或更高版本。远端文件浏览需要服务器安装 Python 3.8 或更高版本，并支持非交互式 SSH 登录。DMG 使用本地签名，尚未经过 Apple 公证。

画面取自 Relay，主机、文件和终端输出使用演示数据。
