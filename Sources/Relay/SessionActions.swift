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
            throw RemoteFailure(tr("Cannot verify session identity. Refresh and try again."))
        }
        let target=SSH.quote(entry.name)
        let isZ=entry.kind == .zmx
        return SSH.environment + #"""
        current=$(
        (
        \#(SSH.probe)
        ) | RELAY_TARGET=\#(target) awk -F '\t' '$1=="\#(isZ ? "R_Z":"R_T")" && ("@" $2)==("@" ENVIRON["RELAY_TARGET"]) {print $6; exit}'
        )
        if [ "$current" != \#(SSH.quote(entry.instance)) ]; then
        """# + "\n"
    }
    private var tmuxID:String {SSH.quote(String(entry.instance.split(separator:"-").last ?? ""))}

    func resumeCommand(mismatchNonce:String?=nil)->String {
        guard let check=try? identityGuard() else {return "exit 1"}
        let action=entry.kind == .zmx ? "zmx attach "+SSH.quote(entry.name) : "tmux attach-session -t "+tmuxID
        let message=SSH.quote(tr("The original session ended or was replaced. Check the server."))
        let signal=mismatchNonce.map { "  printf '\\033]0;%s\\007' \(SSH.quote($0))\n" } ?? ""
        return check + """
        \(signal)  echo \(message)
          exit 1
        fi
        exec \(action)
        """
    }

    /// Negotiates live session attachment in one SSH round-trip for explicit user
    /// opens and reconnects: attaches to any live session of the same kind/name
    /// (even if its pid/created rotated), cleans dead ZMX tombstones when allowed,
    /// and optionally starts a fresh clean session with the same name without
    /// replaying startup commands.
    func connectCommand(allowRecreate:Bool=true)->String {
        guard entry.kind != .plain,RemoteSession.validName(entry.name,for:entry.kind) else {return "exit 1"}
        let q=SSH.quote(entry.name)
        let recreateNotice=SSH.quote(tr("Original session ended. Starting a fresh session with the same name…"))
        let endedNotice=SSH.quote(tr("Session ended. Go back and refresh the list."))
        if entry.kind == .tmux {
            let missing = allowRecreate
                ? "printf '%s\\n' \(recreateNotice)\nexec tmux new-session -s \(q)"
                : "echo \(endedNotice)\nexit 1"
            return SSH.environment + """
            if [ -n "${ZSH_VERSION-}" ]; then unsetopt EQUALS; fi
            command -v tmux >/dev/null 2>&1 || exit 127
            if tmux has-session -t =\(q) 2>/dev/null; then
              exec tmux attach-session -t =\(q)
            fi
            \(missing)
            """
        }
        let missing = allowRecreate
            ? "printf '%s\\n' \(recreateNotice)\nexec zmx attach \(q)"
            : "echo \(endedNotice)\nexit 1"
        let endedAction = allowRecreate
            ? "zmx kill \(q) --force >/dev/null 2>&1 || true\n  " + missing.replacingOccurrences(of:"\n",with:"\n  ")
            : "echo \(endedNotice)\n  exit 1"
        return SSH.environment + #"""
        command -v zmx >/dev/null 2>&1 || exit 127
        zmx_state=$(
        zmx list 2>/dev/null | RELAY_TARGET=\#(q) awk -F '\t' '
          {sub(/^[ ]*/, "", $1)}
          $1 == ("name=" ENVIRON["RELAY_TARGET"]) {
            ended=0
            for (i=2; i<=NF; i++) if ($i ~ /^ended=/) ended=1
            print (ended ? "ended" : "live")
            found=1; exit
          }
          END { if (!found) print "missing" }'
        )
        if [ "$zmx_state" = "live" ]; then
          exec zmx attach \#(q)
        elif [ "$zmx_state" = "ended" ]; then
          \#(endedAction)
        elif zmx list --short 2>/dev/null | grep -Fxq -- \#(q); then
          exec zmx attach \#(q)
        else
          \#(missing)
        fi
        """#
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
            sessionError=tr("Session list changed. Refresh and select again.")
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
                    sessionError=tr("The original session ended or was replaced. No other session was deleted.")
                default:
                    sessionError=tr("The server did not confirm deletion of “{0}”. Check the session status.", target.entry.name)
                }
            } catch {
                sessionError=tr("Could not confirm deletion of “{0}”.", target.entry.name)+error.localizedDescription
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
        Button(tr("Open Session"),systemImage:"arrow.up.left.and.arrow.down.right"){m.open(target.host,target.entry)}
        if m.consoles.contains(where:{target.matches($0.host,$0.item) && !$0.ended}) {
            Button(tr("Disconnect and Keep Session"),systemImage:"pause.circle"){m.detach(target)}
        }
        Divider()
        Button(tr("Delete Remote Session…"),systemImage:"trash",role:.destructive){m.termination=target}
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
                        .accessibilityLabel(tr("Manage Session · ")+target.entry.name).help(tr("Manage Session"))
                    }
                }.frame(width:32,height:card ? 52:36).padding(.trailing,card ? 8:0)
            }
    }
}

struct SessionAlerts:ViewModifier {
    @EnvironmentObject var m:Workspace
    func body(content:Content)->some View {
        content.alert(tr("Delete remote session?"),isPresented:Binding(get:{m.termination != nil},set:{if !$0 {m.termination=nil}}),presenting:m.termination){ target in
            Button(tr("Cancel"),role:.cancel){}
            Button(tr("Delete Remote Session"),role:.destructive){m.endSession(target)}
        } message:{ target in
            Text(tr("Delete the {1} session “{2}” on “{0}”? All tasks will stop and connections will close. Unsaved work may be lost. This cannot be undone.", target.host.name, target.entry.kind.rawValue, target.entry.name))
        }
        .alert(tr("Session Management"),isPresented:Binding(get:{m.sessionError != nil},set:{if !$0 {m.sessionError=nil}})){
            Button(tr("OK"),role:.cancel){}
        } message:{Text(m.sessionError ?? "")}
    }
}
