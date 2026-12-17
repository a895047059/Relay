import SwiftUI

struct ShortcutGuide:View {
    @Environment(\.chrome) private var chrome
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    private struct Grouping:Identifiable {
        let id:String
        let icon:String
        let rows:[(String,String)]
        init(_ name:String,_ icon:String,_ rows:[(String,String)]) {id=name;self.icon=icon;self.rows=rows}
    }
    private var groups:[Grouping] { [
        Grouping(tr("Input and Editing"),"text.cursor",[
            (tr("Insert a new line"),tr("⇧ Return  /  ⌥ Return")),(tr("Go to start or end of line"),"⌘ ←  /  →"),
            (tr("Move by word"),"⌥ ←  /  →"),(tr("Delete previous word"),"⌥ ⌫"),(tr("Delete to start of line"),"⌘ ⌫"),
            (tr("View pending Codex questions"),"⌥ ↑")]),
        Grouping(tr("Paste and Transfer"),"doc.on.clipboard",[
            (tr("Select text locally"),tr("Hold ⇧ and drag")),(tr("Copy selection"),"⌘ C  /  ⌃ C"),
            (tr("Paste text, screenshots or files"),"⌘ V"),(tr("Paste images or files first"),"⌃ V"),
            (tr("Send Ctrl + V to the server"),"⌃ ⌘ V"),(tr("Paste plain text only"),"⇧ ⌘ V"),
            (tr("Upload local paths from clipboard"),"⌥ ⌘ V"),(tr("Choose a file and copy its remote path"),"⇧ ⌘ U"),
            (tr("Toggle mouse selection"),"⇧ ⌘ S")]),
        Grouping(tr("Terminal and Search"),"magnifyingglass",[
            (tr("Find in terminal output"),"⌘ F"),(tr("Find selected text"),"⌘ E"),(tr("Next / Previous"),"⌘ G  /  ⇧ ⌘ G"),
            (tr("Close Find"),"⇧ ⌘ F"),(tr("Scroll to top or bottom"),"⌘ ↑  /  ↓"),(tr("Zoom in / out / reset"),"⌘ +  /  −  /  0")]),
        Grouping(tr("Navigation and Connections"),"rectangle.on.rectangle",[
            (tr("Return to session list"),"⌃ Esc  /  ⌘ ["),(tr("Open terminals 1 to 8"),"⌘ 1 – 8"),(tr("Switch to last terminal"),"⌘ 9"),
            (tr("Previous / next terminal"),"⇧ ⌘ [  /  ]"),(tr("Cycle forward"),"⌃ Tab"),(tr("Cycle backward"),"⇧ ⌃ Tab"),
            (tr("Disconnect current terminal"),"⌘ W  /  ⇧ ⌘ W")]),
        Grouping(tr("Workspace"),"sidebar.left",[
            (tr("New Local Terminal"),"⇧ ⌘ T"),(tr("Select Server"),"⌘ K"),(tr("Refresh session list"),"⌘ R"),(tr("Add Server"),"⌘ N"),(tr("New Persistent Session"),"⌘ T"),
            (tr("Connect Directly"),"⇧ ⌘ D"),(tr("Toggle Sidebar"),"⌃ ⌘ S"),(tr("Settings"),"⌘ ,"),(tr("Keyboard Shortcuts"),"⌘ /")])
    ] }
    private var matching:[Grouping] {
        if query.isEmpty {return groups}
        return groups.compactMap { group in
            let rows=group.rows.filter{(group.id+$0.0+$0.1).localizedCaseInsensitiveContains(query)}
            return rows.isEmpty ? nil:Grouping(group.id,group.icon,rows)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:12) {
                Text(tr("Shortcuts")).font(.title2.weight(.semibold))
                Spacer()
                TextField(tr("Search actions or keys"),text:$query).textFieldStyle(.roundedBorder).frame(width:200)
                Button(tr("Done")){dismiss()}.keyboardShortcut(.cancelAction)
            }
            Divider()
            ScrollView {
                if matching.isEmpty {Text(tr("No matching shortcuts")).foregroundStyle(chrome.quiet).padding(30)}
                LazyVGrid(columns:[GridItem(.flexible(),alignment:.top),GridItem(.flexible(),alignment:.top)],alignment:.leading,spacing:20) {
                    ForEach(matching) {group in
                        VStack(alignment:.leading,spacing:9) {
                            Label(group.id,systemImage:group.icon).fontWeight(.semibold).foregroundStyle(chrome.brand)
                            ForEach(group.rows,id:\.0) {row in
                                HStack(spacing:4) {
                                    Text(row.0)
                                    Spacer(minLength:2)
                                    Text(row.1).fontWeight(.medium).padding(.horizontal,6).padding(.vertical,2)
                                        .background(chrome.fog,in:RoundedRectangle(cornerRadius:5))
                                }.font(.system(size:12))
                            }
                        }.padding(.trailing,12)
                    }
                }.padding(.vertical,3)
            }
            Divider()
            Text(tr("Drop a file or paste a screenshot to insert its remote path. Press Return to send. Line breaks work in multiline editors such as Codex and AGY. A regular shell may execute the command immediately."))
                .hint()
        }.padding(22).frame(width:710,height:550)
    }
}
