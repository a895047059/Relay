# Relay user guide

[Download and installation](../README.md) · [简体中文](Guide.zh-CN.md)

Relay is a native macOS terminal workspace for Apple Silicon. SwiftUI and AppKit provide the interface, SwiftTerm renders the terminal with Metal where available, and macOS OpenSSH handles SSH connections.

## Change the language

Press **⌘,** to open **Settings**. Next to the globe, choose **Language**. English is the default. You can also choose 简体中文, 繁體中文, 日本語, 한국어, Deutsch, Français, Español, Português (Brasil) or Русский. Relay remembers your choice on this Mac. Switching languages keeps your active shells and drafts in place. It leaves commands, terminal output, filenames and server names unchanged. macOS dialogs may follow the system language.

## Choose the right kind of session

| If you want to… | Open | What happens when you leave |
| --- | --- | --- |
| Run commands on this Mac | <kbd>⇧ ⌘ T</kbd> | Switching tabs keeps the shell running. Closing it or quitting Relay ends it. |
| Do a quick task over SSH | **Connect Directly** | A dropped connection can end the task. |
| Leave a remote build running | **New Session** with ZMX or tmux | The remote session can keep running after disconnecting. Reattach while the original session still exists. |

The local terminal starts a login shell in your home directory. You don’t need to enable Remote Login on the Mac. To keep a local job running after Relay quits, use a local multiplexer such as tmux.

## Connect to a host

1. Press <kbd>⌘ K</kbd> or click the server icon at the bottom of the sidebar. Relay reads your SSH configuration. Pick a host and press Return, or double-click it. Use the pencil to edit a host. Edits to an imported host stay in Relay.
2. Choose your existing SSH configuration, password authentication, or a private key. You can use the macOS Keychain or an SSH agent for a passphrase-protected key. Changes take effect on the next connection.
3. On the first connection, verify the host key fingerprint with the server owner. Session discovery, remote previews, transfers and installation require a trusted host key and an SSH login that works without a prompt.
4. Select an existing session or create one. ZMX is the default. If needed, **Install and Create** installs ZMX in the remote user’s `~/.local/share/relay/bin` directory. Relay includes builds for Linux and macOS on arm64 and x86_64.

Other clients attached to the same session can share input and change the remote terminal size. Disconnecting from the card menu leaves the remote session running. **Delete Remote Session…** terminates it for everyone after confirmation.

## Find and resume work

- **This Mac** stays first. Remote hosts are sorted by name. Each group shows its five most recently used sessions first. Expand the group to see the rest, or search open sessions.
- Moving green bars mean Relay recognized a running task. Yellow indicates an unseen completion or exit. Opening the session clears the mark. Silent output alone doesn’t establish that a task is finished. The idle timer measures your interaction, not remote output.
- Click a host to see session cards. Relay polls only the visible page of up to 12 previews at roughly 1.6-second intervals. Hiding previews, entering a terminal or minimizing the window stops polling.
- Click a card to enter it. Press <kbd>⌘ [</kbd> or <kbd>Control Esc</kbd> to return. A blue border means the terminal frame is selected. Press Return to return focus to input. Escape in the input area goes to the remote program.

Relay remembers verified tmux and ZMX sessions across relaunches and upgrades. It stores connection identifiers, order, activity times and terminal size locally for restoration. The restoration record excludes terminal contents, typed input and passwords.

After a network interruption or wake, Relay attempts to reattach. If it stops trying, select **Reconnect**. Relay won’t automatically attach to a changed host, user, port or session instance. Closed tabs, plain SSH connections and terminated sessions cannot be restored. Don’t rely on a session surviving a server reboot.

## Keyboard and clipboard

| Shortcut | Action |
| --- | --- |
| <kbd>⌘ /</kbd> | Search keyboard shortcuts |
| <kbd>⌘ 1</kbd> through <kbd>⌘ 8</kbd> | Switch in sidebar order |
| <kbd>⌘ 9</kbd> | Switch to the last terminal |
| <kbd>Control Tab</kbd> or <kbd>Control Shift Tab</kbd> | Move forward or backward |
| <kbd>⌘ F</kbd>, <kbd>⌘ G</kbd>, <kbd>⇧ ⌘ G</kbd> | Find text, next match, previous match |
| <kbd>⇧ ⌘ S</kbd> | Toggle text selection in mouse-aware programs |
| <kbd>⌘ C</kbd> or <kbd>⌘ V</kbd> | Copy or paste |
| <kbd>⇧ ⌘ V</kbd> | Paste plain text only |
| <kbd>⌥ ⌘ V</kbd> | Upload a list of local paths after confirmation |
| <kbd>⇧ ⌘ U</kbd> | Upload a single file and copy its remote path |
| <kbd>⌘ +</kbd>, <kbd>⌘ −</kbd>, <kbd>⌘ 0</kbd> | Increase, decrease or reset text size |

Hold Shift while selecting text in tmux. Control-C copies a local selection if there is one. Without a selection it can interrupt the running program. If the clipboard holds text and an image, Command-V favors text and Control-V favors the image. Control-Command-V sends the original Control-V to the remote program.

In a recognized empty Codex prompt inside tmux or ZMX, the speech bubble toggles a multiline draft. Return submits and Shift-Return or Option-Return adds a line. Drafts stay in memory while switching sessions and disappear when you close the tab or quit. In a regular shell, pasted line breaks may execute commands immediately.

## Files and previews

Open the folder icon to browse the current directory, or click a recognized path in terminal output. For SSH, Relay uses the reported working directory if available and otherwise falls back to the remote home directory. Remote browsing requires Python 3.8 or later. Listings load on demand in pages of 200 entries.

- **Local shell.** Dropping or pasting files inserts paths. Screenshots go to a local cache. Nothing is uploaded.
- **Remote shell.** Pasting or dropping files uploads them into a unique folder under `~/.local/share/relay/uploads`. The progress indicator shows the transfer. Relay inserts the resulting path without pressing Return. If you switch sessions or keep typing, choose **Insert Path** when ready. Removing a draft attachment removes the reference only. Clean up uploaded files on the host when no longer needed.
- **Two panes.** The Mac is on the left and the remote host on the right. Drag between panes, from Finder into the remote pane, or from the remote pane to Finder. Click a folder to enter it or its download arrow to save it as a ZIP. Downloads require confirmation. Relay remembers your chosen download folder. Dragging to Finder uses the drop destination.
- **Previews.** Relay can display images, static HTML, PDF, UTF-8 text and selected Quick Look formats. HTML scripts and external resources are disabled in the preview. Only open a trusted document in a browser. A page with linked assets may need its entire directory.
- **Cache.** Confirming a download saves the cached original and updates the preview to point to the saved copy. Cleanup runs every 30 minutes, targets cached previews older than six hours and applies a 512 MiB budget. Active previews and files you’ve saved are excluded.

Pasting into a remote terminal allows up to 50 items, 100 MB total and 10,000 entries including descendants. The file manager accepts up to 100 top-level upload items and 50,000 entries. Folder archives include hidden files. Inspect folders for credentials before sending them. Folder downloads skip symbolic links and special files. File manager uploads stop if they encounter either.

## Passwords and remote Macs

The official build uses the signed RelayKeychain helper to access saved credentials. If macOS asks for access, check the requesting app and the account before granting persistent access. A locked keychain, revoked permission or a changed signing identity can cause another prompt. Avoid granting access to all apps.

Automatic unlocking of a remote Mac’s login keychain is optional and off by default. Once Relay identifies the host as macOS, edit the host to enable it. Use this only for a Mac you trust. It requires the remote Python 3 supplied with Apple’s command line tools and a trusted SSH fingerprint. Interactive connections can trigger an unlock. Background previews do not. Turning the option off does not relock a keychain that is already open.

## Appearance and updates

The palette offers 12 presets and imports local Ghostty themes. Some presets adapt colors from [iTerm2 Color Schemes](https://github.com/mbadolato/iTerm2-Color-Schemes). Theme changes apply to the workspace and open terminals.

In the official build, choose **Check for Updates…** from the Relay menu. Settings offer automatic updates, notifications only, or manual checks. By default Relay checks daily, downloads in the background and installs on quit. Updates use a signed feed, with a full package available if a delta cannot be applied. Save work in temporary shells before quitting.

The community build has an independent Keychain service, app identifier and preview cache. It does not use the official update feed. Rebuild from source to update. Your Mac may ask for Keychain access again after a rebuild.

## Development and credits

Edit `Sources/Relay` and `Tests/RelayTests` in the checkout. Run `bash Scripts/community.sh` to regenerate the isolated build under `.build/community`. Run `swift test -c release` to test the original sources after dependency preparation.

Relay is [MIT licensed](../LICENSE). It uses [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm/tree/a3dd7830c17fb03bb81f21d1f4b3bc8781a965ef), [ZMX 1.0.2](https://github.com/neurosnap/zmx/releases/tag/v1.0.2) and [Sparkle 2.11.0](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0). Build preparation disables remote OSC 52 clipboard access and adapts selected character widths for tmux. Dependency licenses ship in `Contents/Resources`.
