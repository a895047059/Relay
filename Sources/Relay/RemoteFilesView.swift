import SwiftUI

struct RemoteFilesView:View {
    @ObservedObject var model:FileBrowser
    var body:some View {
        VStack(spacing:0) {
            if model.loadingPreview {
                PreviewLoading(name:(model.target as NSString).lastPathComponent,meter:model.meter)
            } else if let preview=model.preview {
                HStack(spacing:10) {
                    Button {model.back()} label:{Label(tr("Back to Folder"),systemImage:"chevron.left")}
                    Text(verbatim:(model.target as NSString).lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle).help(model.target)
                    Spacer()
                    if preview.isHTML && RemotePreview.html(model.target) {
                        Button {
                            if preview.reference.temporary {model.open(model.target,download:true,browser:true)}
                            else {model.openBrowser(preview.reference.url)}
                        } label:{Label(tr("Open in Browser"),systemImage:"safari")}
                            .help(tr("Only open trusted pages. Your browser may run scripts."))
                    }
                    if preview.reference.temporary {
                        Button {model.open(model.target,download:true)} label:{Label(tr("Download"),systemImage:"arrow.down.to.line")}
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button {NSWorkspace.shared.activateFileViewerSelecting([preview.reference.url])} label:{
                            Label(tr("Show in Finder"),systemImage:"folder")
                        }.help(preview.reference.url.path)
                    }
                }.disabled(model.busy).padding(.horizontal,12).frame(height:40)
                Divider()
                PreviewContent(preview:preview).id(preview.id).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                HStack(spacing:0) {
                    FilePane(model:model,local:model.local,remote:false)
                    if !model.localOnly {
                        Divider()
                        FilePane(model:model,local:model.local,remote:true)
                    }
                }
            }
            Divider()
            footer
        }
        .frame(minWidth:530,minHeight:300).background(Color(nsColor:.windowBackgroundColor))
        .disabled(model.pending != nil).allowsHitTesting(model.pending==nil)
        .overlay {
            if let choice=model.pending {
                Color.black.opacity(0.16).ignoresSafeArea()
                confirmation(choice)
            }
        }
    }
    private func confirmation(_ choice:DownloadChoice)->some View {
        VStack(alignment:.leading,spacing:12) {
            Label(choice.browser ? tr("Download and open in browser?"):tr("Download to this Mac?"),systemImage:"arrow.down.circle.fill")
                .font(.headline).foregroundStyle(.primary).symbolRenderingMode(.hierarchical)
            Text(verbatim:choice.promised?.lastPathComponent ?? choice.filename)
                .font(.body.weight(.medium)).lineLimit(2).truncationMode(.middle).help(choice.path)
            if choice.folder {Text(tr("ZIP includes hidden files and skips links and special files.")).font(.caption)}
            if choice.browser {Text(tr("The browser may run scripts. Make sure you trust the file source.")).font(.caption)}
            VStack(alignment:.leading,spacing:5) {
                Text(choice.explicitDestination ? tr("Save to"):tr("Default download folder")).foregroundStyle(.secondary).font(.caption)
                HStack {
                    Image(systemName:"folder.fill").foregroundStyle(.blue)
                    Text(verbatim:(choice.directory.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1).truncationMode(.middle).help(choice.directory.path)
                    Spacer()
                    if !choice.explicitDestination {
                        Button(tr("Change…")) {model.local.choose(start:choice.directory) {model.pending?.directory=$0}}
                    }
                }
            }
            Divider()
            HStack {
                Spacer()
                Button(tr("Cancel")){model.reject()}.keyboardShortcut(.cancelAction)
                Button(choice.browser ? tr("Download and Open"):tr("Download")){model.confirm()}.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.padding(18).frame(width:364).background(.regularMaterial,in:RoundedRectangle(cornerRadius:13))
            .shadow(color:.black.opacity(0.18),radius:14,y:5)
    }
    private var footer:some View {
        HStack(spacing:8) {
            if model.busy {
                if model.loadingPreview {
                    Text(model.localOnly ? tr("Reading local files…"):tr("Save the original file when the preview is ready")).foregroundStyle(.secondary)
                    Spacer()
                } else {
                    Text(model.message).lineLimit(1).truncationMode(.middle).frame(maxWidth:170,alignment:.leading)
                    FileProgress(meter:model.meter)
                }
                Button(tr("Cancel")){model.cancel()}
            } else if !model.error.isEmpty {
                Image(systemName:"exclamationmark.circle").foregroundStyle(.orange)
                Text(model.error).lineLimit(2).help(model.error)
                Spacer()
                if model.canSave {Button(tr("Download Original")){model.open(model.target,download:true)}}
                Button(tr("Back to Folder")){model.back()}
            } else {
                if let saved=model.saved {
                    Label(tr("Downloaded ")+saved.lastPathComponent,systemImage:"checkmark.circle.fill")
                        .foregroundStyle(.green).lineLimit(1).truncationMode(.middle)
                    if model.preview==nil {Button(tr("Show in Finder")){NSWorkspace.shared.activateFileViewerSelecting([saved])}}
                } else if !model.message.isEmpty {Text(model.message).foregroundStyle(.secondary).lineLimit(1)}
                else {Text(model.localOnly ? tr("Click to preview or drag to the terminal to insert a path"):tr("Drag to the other pane or Finder to transfer. Folders download as ZIP.")).foregroundStyle(.secondary).lineLimit(1)}
                Spacer()
                if model.localOnly {
                    Button(tr("Open Folder in Finder")){NSWorkspace.shared.open(model.local.directory)}
                } else {Button(tr("Default Download Folder…")) {
                    model.local.choose(start:model.local.preferred ?? LocalFiles.downloads,save:true) {model.local.load($0)}
                }.help((model.local.preferred ?? LocalFiles.downloads).path)}
            }
        }.font(.callout).controlSize(.small).padding(.horizontal,12).frame(height:36)
    }
}

private struct FilePane:View {
    @ObservedObject var model:FileBrowser
    @ObservedObject var local:LocalFiles
    let remote:Bool
    @State private var searching=false
    @FocusState private var searchFocus:Bool
    private var path:String {remote ? model.listing?.path ?? ".":local.directory.path}
    private var rows:[TransferRow] {remote ? model.remoteRows:local.rows}
    private var page:Int {remote ? model.previousPages.count:local.page}
    private var more:Bool {remote ? !(model.listing?.after ?? "").isEmpty:local.more}
    private var filter:Binding<String> {remote ? $model.filter:$local.filter}
    private var loading:Bool {remote ? model.busy:local.loading}
    private func refresh(_ query:String="") {
        if remote {model.browse(path,query:query)} else {local.load(query:query)}
    }
    private func tool(_ symbol:String,_ help:String,_ action:@escaping ()->Void)->some View {
        Button(action:action) {Image(systemName:symbol).frame(width:21,height:22).contentShape(Rectangle())}
            .buttonStyle(.borderless).help(help).accessibilityLabel(help)
    }
    var body:some View {
        VStack(spacing:0) {
            VStack(spacing:0) {
                HStack(spacing:5) {
                    Image(systemName:remote ? "server.rack":"laptopcomputer").foregroundStyle(.secondary)
                    Text(remote ? tr("Remote"):tr("This Mac")).font(.headline)
                    Spacer()
                    if remote {
                        tool("terminal",tr("Session Folder")){model.browse(".")}
                        tool("house",tr("Remote Home")){model.browse("~")}
                        tool("tray.and.arrow.down",tr("Remote Downloads")){model.browse("~/Downloads")}
                        tool("arrow.down.to.line",tr("Download Folder as ZIP")){model.ask(path,folder:true)}.disabled(path=="/" || model.listing==nil)
                    } else {
                        tool("folder",tr("Choose Local Folder")){local.choose(start:local.directory){local.load($0)}}
                        tool("house",tr("Local Home")){local.load(FileManager.default.homeDirectoryForCurrentUser)}
                        tool("tray.and.arrow.down",tr("Default download folder")){local.load(local.preferred ?? LocalFiles.downloads)}
                    }
                    tool("arrow.clockwise",tr("Refresh")){refresh(filter.wrappedValue)}
                }.frame(height:33)
                HStack(spacing:6) {
                    if searching {
                        Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                        TextField(tr("Type a name and press Return to search"),text:filter).focused($searchFocus)
                            .onSubmit{refresh(filter.wrappedValue)}
                        tool("xmark.circle.fill",tr("Exit Search")){searching=false;refresh()}
                    } else {
                        tool("arrow.up",tr("Parent Folder")) {
                            if remote {model.browse((path as NSString).deletingLastPathComponent)}
                            else {local.load(local.directory.deletingLastPathComponent())}
                        }.disabled(path=="/" || path==".")
                        if remote {
                            TextField(tr("Enter a remote path and press Return"),text:$model.address).textFieldStyle(.plain).onSubmit{model.enter()}.help(path)
                        } else {
                            Text(verbatim:(path as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1).truncationMode(.middle).frame(maxWidth:.infinity,alignment:.leading).help(path)
                        }
                        tool("magnifyingglass",tr("Search This Folder")){searching=true;searchFocus=true}
                    }
                }.font(.callout).frame(height:27).padding(.bottom,4)
            }.padding(.horizontal,10).disabled(loading || model.downloading)
            Divider()
            FileTable(model:model,remote:remote,rows:rows)
                .background(Color(nsColor:.textBackgroundColor))
                .overlay {
                    if rows.isEmpty || (!remote && !local.error.isEmpty) {
                        VStack(spacing:7) {
                            if loading {ProgressView().controlSize(.small)}
                            else {
                                Image(systemName:"folder").font(.title2)
                                Text(!remote && !local.error.isEmpty ? local.error:!filter.wrappedValue.isEmpty ? tr("No matching files"):
                                    remote && model.listing==nil ? tr("Click the terminal icon above to open the session folder"):model.localOnly ? tr("Empty folder"):tr("Empty folder. Drop files here."))
                            }
                        }.font(.callout).foregroundStyle(.secondary).allowsHitTesting(false)
                    }
                }
            if page>0 || more {
                HStack {
                    tool("chevron.left",tr("Previous Page")){if remote {model.page(false)} else {local.show(page-1)}}.disabled(page==0)
                    Text(tr("Page {0}", page+1)).font(.caption)
                    tool("chevron.right",tr("Next Page")){if remote {model.page(true)} else {local.show(page+1)}}.disabled(!more)
                }.disabled(loading)
            }
        }.frame(minWidth:0,maxWidth:.infinity)
    }
}
private struct FileProgress:View {
    @ObservedObject var meter:FileMeter
    @Environment(\.accessibilityReduceMotion) var reduce
    var body:some View {
        let (done,total)=meter.sample
        if let total,total>0 {
            let fraction=Double(done)/Double(total)
            ProgressView(value:fraction).progressViewStyle(.linear).animation(reduce ? nil:.linear(duration:0.12),value:done)
            Text(fraction,format:.percent.precision(.fractionLength(0))).monospacedDigit()
        } else {
            ProgressView().progressViewStyle(.linear)
        }
        if done>0 {Text(ByteCountFormatter.string(fromByteCount:done,countStyle:.file)).monospacedDigit().foregroundStyle(.secondary)}
    }
}
