# A file path on a server. A preview on your Mac.

[简体中文](zh-CN.md) · [Get Relay for Mac](https://github.com/a895047059/Relay/releases/latest) · [Download the 24-second video](https://github.com/a895047059/Relay/raw/refs/heads/main/Docs/Tour/Relay-Tour.mp4)

Your SSH session just printed `~/Orbit/dist/orbit.png`. Click the path in Relay to see the cover before deciding which files to keep.

[![Relay opens the cover from terminal output, then returns to the two-pane file browser.](Quicklook.webp)](Relay-Tour.mp4)

## One sidebar for seven sessions

The Mac mini is exporting three cover sizes. A Linux host is serving the docs. Your local shell is running tests. Green bars mark active tasks. A yellow dot marks a finished task you haven't checked yet.

![Relay showing local tests, Mac mini builds, and Linux services beside the export results](Workspace.png)

If your connection drops, you can reattach to a tmux or ZMX session that's still running on the remote host.

## Check the result before saving it

Open an image, PDF or static HTML file in the preview window. Relay caches the preview temporarily. HTML scripts and external resources are disabled.

![The Orbit cover opened in Relay over the same terminal session](Preview.png)

## Take just the files you need

Drag a file from the remote pane on the right to the local pane on the left, or drop it into Finder. Drag in the opposite direction to upload. Relay downloads folders as ZIP archives.

![Local Downloads and the remote Orbit export directory in the same window](Transfer.png)

[Install Relay](../../README.md#install-relay) · [Build from source](../../README.md) · [MIT license](../../LICENSE)

Requires Apple Silicon and macOS 14 or later. Remote browsing needs Python 3.8+ on the host and noninteractive SSH access. The DMG is locally signed and has not been notarized by Apple.

The walkthrough uses Relay with sample hosts, files and terminal output. The interface and captions in the video are in Simplified Chinese.
