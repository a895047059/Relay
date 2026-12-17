import Foundation
// Compiled inside the pinned SwiftTerm target. Call only under terminalLock.
public enum RelayPromptState: Sendable {
    case refreshing, absent, ready(row:Int, rows:Int)
}

extension Terminal {
    func relayPrompt() -> (row:Int, rows:Int)? {
        let b = displayBuffer
        guard options.relayPrompts, bracketedPasteMode, !synchronizedOutputActive,
              b.yDisp == b.yBase, b.x == 2, b.y >= 1, b.y + 2 < rows, cols >= 28 else { return nil }
        var i = b.yBase + b.y
        guard i + 2 < b.lines.count else { return nil }
        func text(_ row:Int) -> String {
            displayText(buffer:b,line:row,columns:cols).trimmingCharacters(in:.whitespaces)
        }
        // A full-width tmux status line can push the painted rows up one
        // while the final absolute cursor command still targets the old row.
        if b.lines[i][0].code != 0x203A {
            guard options.relayTmux, b.y >= 2, b.y >= rows-7, b.yBase+rows <= b.lines.count,
                  b.lines[i-1][0].code == 0x203A,
                  text(b.yBase+rows-1).isEmpty,
                  text(i+1).lowercased().contains("gpt-") || text(i+1).contains("shortcuts") else {return nil}
            i -= 1
        }
        let line = b.lines[i]
        guard line.count >= 3, line[0].code == 0x203A, line[2].attribute.style.contains(.dim),
              !line[0].attribute.style.contains(.inverse) else { return nil }
        guard text(i-1).isEmpty, text(i+1).isEmpty else { return nil }
        let status = text(i+2)
        guard status.contains("shortcuts") || status.lowercased().contains("gpt-") ||
              (text(i).hasPrefix("› Ask Codex") && !status.isEmpty) else { return nil }
        return (i-b.yBase,rows)
    }

    // Only recolor a bounded, uniform Codex message band in the render copy.
    // No writes to history, selected text, OSC links, or PTY data.
    func relayHistory(_ copy:BufferLine, buffer b:Buffer, at index:Int, anchor:Int) {
        guard cols >= 28, copy.count >= cols,
              case .trueColor = copy[0].attribute.bg else { return }
        let color = copy[0].attribute.bg
        guard copy[cols-1].attribute.bg == color else { return }
        func matching(_ n:Int) -> Bool {
            guard n >= 0, n < b.lines.count else {return false}
            let row = b.lines[n]
            return row.count >= cols && row[0].attribute.bg == color && row[cols-1].attribute.bg == color
        }
        var start = index
        while start > index-12 && matching(start-1) { start -= 1 }
        guard start+2 < anchor, matching(start+1), matching(start+2),
              b.lines[start+1][0].code == 0x203A,
              !b.lines[start+1][2].attribute.style.contains(.dim) else { return }
        var end = start+2
        while end < start+12 && matching(end+1) { end += 1 }
        guard end < anchor, end >= index, !matching(end+1),
              displayText(buffer:b,line:start,columns:cols).trimmingCharacters(in:.whitespaces).isEmpty,
              displayText(buffer:b,line:end,columns:cols).trimmingCharacters(in:.whitespaces).isEmpty else {return}
        for col in 0..<cols {
            var cell = copy[col]
            guard cell.attribute.bg == color else {continue}
            cell.attribute = Attribute(fg:.defaultColor,bg:.defaultColor,style:cell.attribute.style)
            copy[col] = cell
        }
        if index > start && index < end && (index == start+1 || copy[0].code == 32 || copy[0].code == 0) {
            copy[0] = CharData(attribute:Attribute(fg:.ansi256(code:4),bg:.defaultColor,style:.none),code:0x2502)
        }
    }
}
