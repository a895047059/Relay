import SwiftUI

struct RemoteFilesView:View {
    @ObservedObject var model:FileBrowser
    var body:some View {
        VStack(spacing:0) {
            if model.loadingPreview {
                PreviewLoading(name:(model.target as NSString).lastPathComponent,meter:model.meter)
            } else if let preview=model.preview {
                HStack(spacing:10) {
                    Button {model.back()} label:{Label("返回目录",systemImage:"chevron.left")}
                    Text(verbatim:(model.target as NSString).lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle).help(model.target)
                    Spacer()
                    if preview.isHTML && RemotePreview.html(model.target) {
                        Button {
                            if preview.reference.temporary {model.open(model.target,download:true,browser:true)}
                            else {model.openBrowser(preview.reference.url)}
                        } label:{Label("用浏览器打开",systemImage:"safari")}
                            .help("仅在信任此网页时使用，浏览器可能执行脚本")
                    }
                    if preview.reference.temporary {
                        Button {model.open(model.target,download:true)} label:{Label("下载",systemImage:"arrow.down.to.line")}
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button {NSWorkspace.shared.activateFileViewerSelecting([preview.reference.url])} label:{
                            Label("在访达中显示",systemImage:"folder")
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
            Label(choice.browser ? "下载并用浏览器打开？":"下载到本机？",systemImage:"arrow.down.circle.fill")
                .font(.headline).foregroundStyle(.primary).symbolRenderingMode(.hierarchical)
            Text(verbatim:choice.promised?.lastPathComponent ?? choice.filename)
                .font(.body.weight(.medium)).lineLimit(2).truncationMode(.middle).help(choice.path)
            if choice.folder {Text("将打包为 ZIP，包含隐藏文件，跳过链接和特殊文件。").font(.caption)}
            if choice.browser {Text("浏览器可能执行网页脚本，请确认文件来源可信。").font(.caption)}
            VStack(alignment:.leading,spacing:5) {
                Text(choice.explicitDestination ? "保存到":"默认下载目录").foregroundStyle(.secondary).font(.caption)
                HStack {
                    Image(systemName:"folder.fill").foregroundStyle(.blue)
                    Text(verbatim:(choice.directory.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1).truncationMode(.middle).help(choice.directory.path)
                    Spacer()
                    if !choice.explicitDestination {
                        Button("更改…") {model.local.choose(start:choice.directory) {model.pending?.directory=$0}}
                    }
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("取消"){model.reject()}.keyboardShortcut(.cancelAction)
                Button(choice.browser ? "下载并打开":"下载"){model.confirm()}.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.padding(18).frame(width:364).background(.regularMaterial,in:RoundedRectangle(cornerRadius:13))
            .shadow(color:.black.opacity(0.18),radius:14,y:5)
    }
    private var footer:some View {
        HStack(spacing:8) {
            if model.busy {
                if model.loadingPreview {
                    Text(model.localOnly ? "正在读取本机文件…":"预览完成后可保存原文件").foregroundStyle(.secondary)
                    Spacer()
                } else {
                    Text(model.message).lineLimit(1).truncationMode(.middle).frame(maxWidth:170,alignment:.leading)
                    FileProgress(meter:model.meter)
                }
                Button("取消"){model.cancel()}
            } else if !model.error.isEmpty {
                Image(systemName:"exclamationmark.circle").foregroundStyle(.orange)
                Text(model.error).lineLimit(2).help(model.error)
                Spacer()
                if model.canSave {Button("下载原文件"){model.open(model.target,download:true)}}
                Button("返回目录"){model.back()}
            } else {
                if let saved=model.saved {
                    Label("已下载 "+saved.lastPathComponent,systemImage:"checkmark.circle.fill")
                        .foregroundStyle(.green).lineLimit(1).truncationMode(.middle)
                    if model.preview==nil {Button("在访达中显示"){NSWorkspace.shared.activateFileViewerSelecting([saved])}}
                } else if !model.message.isEmpty {Text(model.message).foregroundStyle(.secondary).lineLimit(1)}
                else {Text(model.localOnly ? "点击文件预览，或拖到终端插入路径":"拖到另一栏或访达传输 · 文件夹下载为 ZIP").foregroundStyle(.secondary).lineLimit(1)}
                Spacer()
                if model.localOnly {
                    Button("在访达中打开目录"){NSWorkspace.shared.open(model.local.directory)}
                } else {Button("默认下载目录…") {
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
                    Text(remote ? "远端":"本机").font(.headline)
                    Spacer()
                    if remote {
                        tool("terminal","会话目录"){model.browse(".")}
                        tool("house","远端主目录"){model.browse("~")}
                        tool("tray.and.arrow.down","远端下载目录"){model.browse("~/Downloads")}
                        tool("arrow.down.to.line","下载此目录为 ZIP"){model.ask(path,folder:true)}.disabled(path=="/" || model.listing==nil)
                    } else {
                        tool("folder","选择本机目录"){local.choose(start:local.directory){local.load($0)}}
                        tool("house","本机主目录"){local.load(FileManager.default.homeDirectoryForCurrentUser)}
                        tool("tray.and.arrow.down","默认下载目录"){local.load(local.preferred ?? LocalFiles.downloads)}
                    }
                    tool("arrow.clockwise","刷新"){refresh(filter.wrappedValue)}
                }.frame(height:33)
                HStack(spacing:6) {
                    if searching {
                        Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                        TextField("输入名称后按回车搜索",text:filter).focused($searchFocus)
                            .onSubmit{refresh(filter.wrappedValue)}
                        tool("xmark.circle.fill","退出搜索"){searching=false;refresh()}
                    } else {
                        tool("arrow.up","上一级") {
                            if remote {model.browse((path as NSString).deletingLastPathComponent)}
                            else {local.load(local.directory.deletingLastPathComponent())}
                        }.disabled(path=="/" || path==".")
                        if remote {
                            TextField("输入远端路径后按回车",text:$model.address).textFieldStyle(.plain).onSubmit{model.enter()}.help(path)
                        } else {
                            Text(verbatim:(path as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1).truncationMode(.middle).frame(maxWidth:.infinity,alignment:.leading).help(path)
                        }
                        tool("magnifyingglass","搜索此目录"){searching=true;searchFocus=true}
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
                                Text(!remote && !local.error.isEmpty ? local.error:!filter.wrappedValue.isEmpty ? "没有匹配的文件":
                                    remote && model.listing==nil ? "点击上方终端图标打开会话目录":model.localOnly ? "空文件夹":"空文件夹，可拖入文件")
                            }
                        }.font(.callout).foregroundStyle(.secondary).allowsHitTesting(false)
                    }
                }
            if page>0 || more {
                HStack {
                    tool("chevron.left","上一页"){if remote {model.page(false)} else {local.show(page-1)}}.disabled(page==0)
                    Text("第 \(page+1) 页").font(.caption)
                    tool("chevron.right","下一页"){if remote {model.page(true)} else {local.show(page+1)}}.disabled(!more)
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
