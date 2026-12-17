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
    private let groups=[
        Grouping("输入与编辑","text.cursor",[
            ("输入换行","⇧ 回车  /  ⌥ 回车"),("跳到行首或行尾","⌘ ←  /  →"),
            ("按词移动","⌥ ←  /  →"),("删除前一个词","⌥ ⌫"),("删除至行首","⌘ ⌫"),
            ("查看 Codex 待答问题","⌥ ↑")]),
        Grouping("粘贴与传输","doc.on.clipboard",[
            ("本地选字","按住 ⇧ 拖选"),("复制选中文字","⌘ C  /  ⌃ C"),
            ("粘贴文字、截图或文件","⌘ V"),("粘贴，优先图片或文件","⌃ V"),
            ("向远端发送 Ctrl + V","⌃ ⌘ V"),("只粘贴纯文本","⇧ ⌘ V"),
            ("上传剪贴板中的本机路径","⌥ ⌘ V"),("选择文件并复制远端路径","⇧ ⌘ U"),
            ("切换鼠标选字","⇧ ⌘ S")]),
        Grouping("终端与查找","magnifyingglass",[
            ("查找终端输出","⌘ F"),("查找选中文字","⌘ E"),("下一处 / 上一处","⌘ G  /  ⇧ ⌘ G"),
            ("关闭查找","⇧ ⌘ F"),("滚到顶部或底部","⌘ ↑  /  ↓"),("放大 / 缩小 / 还原","⌘ +  /  −  /  0")]),
        Grouping("切换与连接","rectangle.on.rectangle",[
            ("返回会话列表","⌃ Esc  /  ⌘ ["),("打开第 1 至 8 个终端","⌘ 1 – 8"),("切到最后一个终端","⌘ 9"),
            ("上一个 / 下一个终端","⇧ ⌘ [  /  ]"),("向前切换终端","⌃ Tab"),("向后切换终端","⇧ ⌃ Tab"),
            ("断开当前终端","⌘ W  /  ⇧ ⌘ W")]),
        Grouping("工作区","sidebar.left",[
            ("新建本地终端","⇧ ⌘ T"),("选择服务器","⌘ K"),("刷新会话列表","⌘ R"),("添加服务器","⌘ N"),("新建持久会话","⌘ T"),
            ("直接连接","⇧ ⌘ D"),("显示或隐藏侧栏","⌃ ⌘ S"),("偏好设置","⌘ ,"),("快捷键速查","⌘ /")])
    ]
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
                Text("快捷键").font(.title2.weight(.semibold))
                Spacer()
                TextField("搜索操作或按键",text:$query).textFieldStyle(.roundedBorder).frame(width:200)
                Button("完成"){dismiss()}.keyboardShortcut(.cancelAction)
            }
            Divider()
            ScrollView {
                if matching.isEmpty {Text("没有匹配的快捷键").foregroundStyle(chrome.quiet).padding(30)}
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
            Text("拖入文件或粘贴截图后，远端路径会插入输入区，按回车才发送。换行适用于 Codex、AGY 等多行输入框，普通命令行可能直接执行。")
                .hint()
        }.padding(22).frame(width:710,height:550)
    }
}
