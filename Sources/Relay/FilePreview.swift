import SwiftUI
import WebKit
import PDFKit
import Quartz

// A fresh, nonpersistent web process. No file:// access, script bridge, scripts or external requests.
struct StaticDocument: NSViewRepresentable {
    let data:Data
    let svg:Bool
    let loaded:()->Void
    static let contentSecurityPolicy = "default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:; media-src 'none'; object-src 'none'; frame-src 'none'; child-src 'none'; form-action 'none'; base-uri 'none'; connect-src 'none'; script-src 'none'"
    static let contentRuleListID = "RelayStaticPreview2"
    static let contentRuleListJSON:String = {
        let allowed=["png","jpeg","jpg","gif","webp","bmp","avif","heic","heif","ico","x-icon"]
        let rules=[#"{"trigger":{"url-filter":".*"},"action":{"type":"block"}}"#] +
            allowed.map { #"{"trigger":{"url-filter":"^data:image/\#($0);"},"action":{"type":"ignore-previous-rules"}}"# }
        return "[" + rules.joined(separator:",") + "]"
    }()

    @MainActor private enum RuleCache {
        private static let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("RelayStaticPreviewRules-\(StaticDocument.contentRuleListID)",isDirectory:true)
        private static var cached:WKContentRuleList?
        private static var loading=false
        private static var waiters=[(WKContentRuleList?)->Void]()

        static func load(_ completion:@escaping (WKContentRuleList?)->Void) {
            if let cached {completion(cached);return}
            waiters.append(completion)
            guard !loading else {return}
            loading=true
            guard let store=WKContentRuleListStore(url:storeURL) ?? WKContentRuleListStore.default() else {
                finish(nil);return
            }
            store.lookUpContentRuleList(forIdentifier:StaticDocument.contentRuleListID) { list,_ in
                if let list {finish(list);return}
                store.compileContentRuleList(forIdentifier:StaticDocument.contentRuleListID,
                                             encodedContentRuleList:StaticDocument.contentRuleListJSON) { compiled,_ in
                    finish(compiled)
                }
            }
        }
        private static func finish(_ list:WKContentRuleList?) {
            cached=list
            loading=false
            let callbacks=waiters
            waiters.removeAll(keepingCapacity:false)
            for cb in callbacks {cb(list)}
        }
    }

    static func hardenedHTML(_ raw:Data) -> Data {
        let meta="<meta http-equiv=\"Content-Security-Policy\" content=\"\(contentSecurityPolicy)\">"
        let text=String(decoding:raw,as:UTF8.self)
        var index=text.startIndex
        if text[index...].hasPrefix("\u{feff}") {index=text.index(after:index)}
        func skipIgnorable(_ i:inout String.Index) {
            while i<text.endIndex {
                let slice=text[i...]
                if let first=slice.first,first.isWhitespace {
                    i=text.index(after:i)
                } else if slice.hasPrefix("<!--"),let end=slice.range(of:"-->") {
                    i=end.upperBound
                } else {break}
            }
        }
        skipIgnorable(&index)
        if text[index...].lowercased().hasPrefix("<!doctype"),let close=text[index...].firstIndex(of:">") {
            index=text.index(after:close)
            skipIgnorable(&index)
        }
        if text[index...].lowercased().hasPrefix("<html") {
            let afterTag=text.index(index,offsetBy:5,limitedBy:text.endIndex) ?? text.endIndex
            if afterTag==text.endIndex || text[afterTag].isWhitespace || text[afterTag]==">" {
                if let close=text[index...].firstIndex(of:">") {
                    index=text.index(after:close)
                }
            }
        }
        var out=String()
        out.reserveCapacity(text.count+meta.count)
        out.append(contentsOf:text[..<index])
        out.append(meta)
        out.append(contentsOf:text[index...])
        return Data(out.utf8)
    }

    @MainActor final class Policy:NSObject,WKNavigationDelegate,WKUIDelegate {
        var finish:(()->Void)?
        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {finish?()}
        func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {finish?()}
        func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {finish?()}
        func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,
                     decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
            decisionHandler(action.targetFrame?.isMainFrame==true && action.request.url?.absoluteString=="about:blank" &&
                            action.navigationType == .other ? .allow:.cancel)
        }
        func webView(_ webView:WKWebView,createWebViewWith configuration:WKWebViewConfiguration,
                     for navigationAction:WKNavigationAction,windowFeatures:WKWindowFeatures)->WKWebView? {
            nil
        }
    }
    @MainActor static func makeWebView(coordinator:Policy)->WKWebView {
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript=false
        config.preferences.javaScriptCanOpenWindowsAutomatically=false
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view=WKWebView(frame:.zero,configuration:config)
        view.allowsLinkPreview=false
        view.navigationDelegate=coordinator
        view.uiDelegate=coordinator
        return view
    }
    func makeCoordinator()->Policy {let p=Policy();p.finish=loaded;return p}
    func makeNSView(context:Context)->WKWebView {
        let view=Self.makeWebView(coordinator:context.coordinator)
        let payload=svg ? data : Self.hardenedHTML(data)
        let mime=svg ? "image/svg+xml":"text/html"
        RuleCache.load { [weak view] list in
            guard let view,view.navigationDelegate != nil else {return}
            guard let list else {view.loadHTMLString(tr("Safe preview unavailable. Download to view."),baseURL:nil);return}
            view.configuration.userContentController.add(list)
            view.load(payload,mimeType:mime,characterEncodingName:"utf-8",baseURL:URL(string:"about:blank")!)
        }
        return view
    }
    func updateNSView(_ nsView:WKWebView,context:Context) {}
    static func dismantleNSView(_ nsView:WKWebView,coordinator:Policy) {
        nsView.stopLoading();nsView.navigationDelegate=nil;nsView.uiDelegate=nil
    }
}

struct RemoteImageView:View {
    let image:CGImage
    @State private var scale:CGFloat=1
    var body:some View {
        GeometryReader { geo in
            let fit=min(geo.size.width/CGFloat(image.width),geo.size.height/CGFloat(image.height),1)
            ScrollView([.horizontal,.vertical]) {
                Image(decorative:image,scale:1).resizable()
                    .frame(width:CGFloat(image.width)*fit*scale,height:CGFloat(image.height)*fit*scale)
                    .frame(minWidth:geo.size.width,minHeight:geo.size.height)
            }
        }.overlay(alignment:.bottom) {
            HStack(spacing:14) {
                Button {scale=max(0.5,scale/1.5)} label:{Image(systemName:"minus.magnifyingglass")}.help(tr("Zoom Out"))
                Button(tr("Fit to Window")){scale=1}
                Button {scale=min(8,scale*1.5)} label:{Image(systemName:"plus.magnifyingglass")}.help(tr("Zoom In"))
            }.buttonStyle(.plain).padding(10).background(.regularMaterial,in:Capsule()).padding()
        }
    }
}

struct PreviewLoading:View {
    let name:String
    @ObservedObject var meter:FileMeter
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body:some View {
        let (bytes,total)=meter.sample
        VStack(spacing:12) {
            Image(systemName:"doc.text.magnifyingglass").font(.system(size:31,weight:.light)).foregroundStyle(.secondary)
            Text(verbatim:name).font(.headline).lineLimit(1).truncationMode(.middle).frame(maxWidth:350)
            if let total,total>0,bytes<total {
                let fraction=Double(bytes)/Double(total)
                ProgressView(value:fraction).progressViewStyle(.linear).frame(width:200)
                    .animation(reduce ? nil:.linear(duration:0.12),value:bytes)
                Text(tr("Loading preview · {0}%", Int(fraction*100))).monospacedDigit().foregroundStyle(.secondary)
            } else {
                ProgressView().progressViewStyle(.linear).frame(width:200)
                Text(bytes>0 ? tr("Preparing preview…"):tr("Reading file…")).foregroundStyle(.secondary)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.textBackgroundColor))
    }
}

struct PreviewContent:View {
    let preview:RemotePreview
    @State private var waiting=true
    var body:some View {
        switch preview.body {
        case .web(let data,let svg):
            StaticDocument(data:data,svg:svg,loaded:{waiting=false}).overlay {
                if waiting {
                    ProgressView(svg ? tr("Loading image…"):tr("Loading webpage…")).controlSize(.small)
                        .frame(maxWidth:.infinity,maxHeight:.infinity).background(.background)
                }
            }
        case .image(let image):RemoteImageView(image:image).padding(8)
        case .text(let text):PreviewText(text:text)
        case .pdf(let pdf):PDFContent(document:pdf)
        case .document:DocumentView(url:preview.reference.url)
        }
    }
}

private struct PDFContent:NSViewRepresentable {
    let document:PDFDocument
    func makeNSView(context:Context)->PDFView {
        let view=PDFView()
        view.autoScales=true;view.document=document
        return view
    }
    func updateNSView(_ view:PDFView,context:Context) {}
}

private struct DocumentView:NSViewRepresentable {
    let url:URL
    func makeNSView(context:Context)->QLPreviewView {
        let view=QLPreviewView(frame:.zero,style:.normal)!
        view.autostarts=false
        return view
    }
    func updateNSView(_ view:QLPreviewView,context:Context) {
        if view.previewItem?.previewItemURL != url {view.previewItem=url as NSURL}
    }
    static func dismantleNSView(_ view:QLPreviewView,coordinator:()) {view.close()}
}

private struct PreviewText:NSViewRepresentable {
    let text:String
    func makeNSView(context:Context)->NSScrollView {
        let scroll=NSTextView.scrollableTextView()
        if let field=scroll.documentView as? NSTextView {
            field.isEditable=false;field.isRichText=false;field.isSelectable=true
            field.textContainerInset=NSSize(width:14,height:12)
            field.font = .monospacedSystemFont(ofSize:13,weight:.regular)
            field.layoutManager?.allowsNonContiguousLayout=true
            field.string=text
        }
        return scroll
    }
    func updateNSView(_ view:NSScrollView,context:Context) {}
}
