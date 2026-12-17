import SwiftUI

struct SessionTarget:Equatable {
    let host:Host
    let entry:RemoteSession

    func matches(_ h:Host,_ e:RemoteSession)->Bool {
        host.sameDestination(as:h) && entry.id==e.id
    }
    // Check name and creation identity on the same SSH connection as the action.
    private func identityGuard() throws -> String {
        guard RemoteSession.validName(entry.name),entry.hasInstanceID else {
            throw RemoteFailure("无法核对会话身份，请刷新后再试。")
        }
        let target=SSH.quote(entry.name)
        let isZ=entry.kind == .zmx
        return SSH.environment + #"""
        current=$(
        (
        \#(SSH.probe)
        ) | awk -F '\t' -v name=\#(target) '$1=="\#(isZ ? "R_Z":"R_T")" && ("@" $2)==("@" name) {print $6}'
        )
        if [ "$current" != \#(SSH.quote(entry.instance)) ]; then
        """# + "\n"
    }
    private var tmuxID:String {SSH.quote(String(entry.instance.split(separator:"-").last ?? ""))}

    func resumeCommand()->String {
        guard let check=try? identityGuard() else {return "exit 1"}
        let action=entry.kind == .zmx ? "zmx attach "+SSH.quote(entry.name) : "tmux attach-session -t "+tmuxID
        return check + """
          echo '原会话已结束或已被替换，请返回服务器查看。'
          exit 1
        fi
        exec \(action)
        """
    }

    func terminationCommand() throws -> String {
        let check=try identityGuard()
        let action=entry.kind == .zmx ? "zmx kill "+SSH.quote(entry.name)+" --force":"tmux kill-session -t "+tmuxID
        return check + #"""
          printf '\nRELAY_SESSION_CHANGED\n'
        elif \#(action) >/dev/null 2>&1; then
          printf '\nRELAY_SESSION_ENDED\n'
        else
          printf '\nRELAY_SESSION_FAILED\n'
        fi
        """#
    }
}

extension Workspace {
    func detach(_ target:SessionTarget) {
        for console in consoles where target.matches(console.host,console.item) {
            close(console)
        }
        if selected == target.host && active==nil {refresh()}
    }

    func endSession(_ target:SessionTarget) {
        guard terminating==nil,selected==target.host,active==nil,
              inventory?.entries.contains(target.entry)==true else {
            sessionError="会话列表已变化，请刷新后重新选择。"
            return
        }
        terminating=target
        Task {
            defer {
                terminating=nil
                if selected==target.host {refresh()}
            }
            do {
                let cmd=try target.terminationCommand()
                let result=try await SSH.perform(target.host,command:cmd)
                switch result.split(whereSeparator:{$0.isNewline}).last {
                case "RELAY_SESSION_ENDED":
                    for c in consoles where target.matches(c.host,c.item) &&
                        (c.item.instance.isEmpty || c.item.instance==target.entry.instance) {
                        close(c)
                    }
                case "RELAY_SESSION_CHANGED":
                    sessionError="原会话已结束或已被替换，没有删除其他会话。"
                default:
                    sessionError="服务器未确认删除「\(target.entry.name)」，请检查会话状态。"
                }
            } catch {
                sessionError="未能确认「\(target.entry.name)」的删除结果。"+error.localizedDescription
            }
        }
    }
}

struct SessionOptions:ViewModifier {
    @EnvironmentObject var m:Workspace
    let target:SessionTarget
    let card:Bool
    private var pending:Bool { m.terminating?.matches(target.host,target.entry)==true }
    @ViewBuilder private var actions:some View {
        Button("打开会话",systemImage:"arrow.up.left.and.arrow.down.right"){m.open(target.host,target.entry)}
        if m.consoles.contains(where:{target.matches($0.host,$0.item) && !$0.ended}) {
            Button("断开并保留会话",systemImage:"pause.circle"){m.detach(target)}
        }
        Divider()
        Button("删除远程会话…",systemImage:"trash",role:.destructive){m.termination=target}
            .disabled(m.terminating != nil || m.busy)
    }
    func body(content:Content)->some View {
        content.disabled(pending)
            .contextMenu {if !pending {actions}}
            .overlay(alignment:card ? .topTrailing:.trailing) {
                Group {
                    if pending {ProgressView().controlSize(.small)}
                    else {
                        Menu { actions } label:{
                            Image(systemName:"ellipsis").font(.system(size:14,weight:.semibold))
                                .frame(width:30,height:28).contentShape(Rectangle())
                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("管理会话 "+target.entry.name).help("管理会话")
                    }
                }.frame(width:32,height:card ? 52:36).padding(.trailing,card ? 8:0)
            }
    }
}

struct SessionAlerts:ViewModifier {
    @EnvironmentObject var m:Workspace
    func body(content:Content)->some View {
        content.alert("删除远程会话？",isPresented:Binding(get:{m.termination != nil},set:{if !$0 {m.termination=nil}}),presenting:m.termination){ target in
            Button("取消",role:.cancel){}
            Button("删除远程会话",role:.destructive){m.endSession(target)}
        } message:{ target in
            Text("将从「\(target.host.name)」删除 \(target.entry.kind.rawValue) 会话「\(target.entry.name)」。其中的任务会停止，所有连接都会断开，未保存的内容可能丢失。此操作无法撤销。")
        }
        .alert("会话管理",isPresented:Binding(get:{m.sessionError != nil},set:{if !$0 {m.sessionError=nil}})){
            Button("知道了",role:.cancel){}
        } message:{Text(m.sessionError ?? "")}
    }
}
