import AppKit
import SwiftTerm

enum TerminalKey:Equatable {
    case newline, bytes(String), top, bottom, copy, paste, media, textOnly, path, close, selectMode, upload
    static func match(_ code:UInt16,_ flags:NSEvent.ModifierFlags,composing:Bool,selected:Bool=false)->TerminalKey? {
        guard !composing else {return nil}
        let mods=flags.intersection([.command,.shift,.control,.option])
        switch (code,mods) {
        case (36,.shift),(76,.shift),(36,.option),(76,.option):return .newline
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
            case .newline:
                // Bracketed paste keeps the line break literal in shells as well
                // as Codex, even behind tmux without extended key reporting.
                if terminal.terminalInputStateSnapshot()?.bracketedPasteMode == true {
                    pasteLiteral("\n")
                } else if !terminal.keyboardModes.kittyFlags.isEmpty {
                    terminal.send(txt:"\u{1b}[13;2u")
                } else {
                    terminal.send(txt:"\n")
                }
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
