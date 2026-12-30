import AppKit
import SwiftTerm

enum TerminalKey:Equatable {
    case newline, altNewline, bytes(String), top, bottom, copy, paste, media, textOnly, path, close, selectMode, upload
    static func match(_ code:UInt16,_ flags:NSEvent.ModifierFlags,composing:Bool,selected:Bool=false)->TerminalKey? {
        guard !composing else {return nil}
        let mods=flags.intersection([.command,.shift,.control,.option])
        switch (code,mods) {
        case (36,.shift),(76,.shift):return .newline
        case (36,.option),(76,.option):return .altNewline
        case (123,.command):return .bytes("\u{1}")
        case (124,.command):return .bytes("\u{5}")
        case (123,.option):return .bytes("\u{1b}b")
        case (124,.option):return .bytes("\u{1b}f")
        case (51,.option):return .bytes("\u{17}")
        case (51,.command):return .bytes("\u{15}")
        case (126,.command),(115,.command):return .top
        case (125,.command),(119,.command):return .bottom
        case (8,.command):return .copy
        case (8,.control) where selected:return .copy
        case (9,[.command,.control]):return .bytes("\u{16}")
        case (9,.command):return .paste
        case (9,.control):return .media
        case (9,[.command,.shift]):return .textOnly
        case (9,[.command,.option]):return .path
        case (13,.command):return .close
        case (1,[.command,.shift]):return .selectMode
        case (32,[.command,.shift]):return .upload
        default:return nil
        }
    }

    /// Encodes Shift+Enter / Option+Enter according to the active terminal keyboard protocol:
    /// 1. Kitty keyboard protocol (disambiguate / report-all-keys): CSI 13;2u / CSI 13;3u
    /// 2. xterm XTMODKEYS modifyOtherKeys >= 2 (e.g. tmux extended-keys): CSI 27;2;13~ / CSI 27;3;13~
    /// 3. Legacy fallback (zsh, fish, Claude Code / Codex / Gemini CLI behind plain tmux): ESC+CR
    static func newlineSequence(option:Bool,kittyFlags:KittyKeyboardFlags,modifyOtherKeys:Int)->String {
        if kittyFlags.contains(.disambiguate) || kittyFlags.contains(.reportAllKeys) {
            return option ? "\u{1b}[13;3u":"\u{1b}[13;2u"
        }
        if modifyOtherKeys >= 2 {
            return option ? "\u{1b}[27;3;13~":"\u{1b}[27;2;13~"
        }
        return "\u{1b}\r"
    }
}

extension Console {
    func find(_ action:NSTextFinder.Action) {
        let item=NSMenuItem()
        item.tag=action.rawValue
        terminal.performTextFinderAction(item)
    }

    func perform(_ key:TerminalKey,board:NSPasteboard = .general)->Bool {
        switch key {
        case .copy:
            if terminal.copySelection(to:board) {terminal.selectNone()}
            else {NSSound.beep()}
        case .top:terminal.scrollTo(row:0)
        case .bottom:terminal.scrollTo(row:Int.max)
        case .close:closeRequested?()
        case .selectMode:toggleSelect()
        default:
            guard started,!ended else {return true}
            switch key {
            case .newline, .altNewline:
                let seq = TerminalKey.newlineSequence(
                    option: key == .altNewline,
                    kittyFlags: terminal.keyboardModes.kittyFlags,
                    modifyOtherKeys: terminal.modifyOtherKeysMode)
                terminal.send(txt:seq)
            case .bytes(let text):terminal.send(txt:text)
            case .paste:terminal.paste(terminal)
            case .media:
                if !pasteAttachment(board,preferImage:true) {
                    guard let text=board.string(forType:.string),!text.isEmpty else {
                        NSSound.beep();return true
                    }
                    terminal.pasteText(text)
                }
            case .textOnly:terminal.pasteTextOnly()
            case .path:pasteLocalPath()
            case .upload:if !sending {chooseFile()}
            default:break
            }
        }
        return true
    }
}
