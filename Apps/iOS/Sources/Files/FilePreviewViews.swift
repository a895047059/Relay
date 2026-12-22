import PDFKit
import Photos
import SwiftUI
import UIKit
import WebKit

/// Security-hardened static HTML/SVG preview on iOS matching macOS Relay's StaticDocument:
/// non-persistent WKWebsiteDataStore, JS disabled, link previews disabled, CSP meta injected,
/// WKContentRuleList blocks all external requests except safe data:image/* URIs, and navigation
/// is locked to main-frame about:blank only.
struct HardenedStaticWebView: UIViewRepresentable {
    let data: Data
    let isSVG: Bool
    let onLoaded: () -> Void

    static let contentSecurityPolicy =
        "default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src data:; media-src 'none'; object-src 'none'; frame-src 'none'; child-src 'none'; form-action 'none'; base-uri 'none'; connect-src 'none'; script-src 'none'"
    static let contentRuleListID = "RelayStaticPreviewIOSv1"
    static let contentRuleListJSON: String = {
        let allowed = ["png", "jpeg", "jpg", "gif", "webp", "bmp", "avif", "heic", "heif", "ico", "x-icon"]
        let rules = [#"{"trigger":{"url-filter":".*"},"action":{"type":"block"}}"#] +
            allowed.map { #"{"trigger":{"url-filter":"^data:image/\#($0);"},"action":{"type":"ignore-previous-rules"}}"# }
        return "[" + rules.joined(separator: ",") + "]"
    }()

    @MainActor
    private enum RuleCache {
        private static let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("RelayStaticPreviewRules-\(HardenedStaticWebView.contentRuleListID)", isDirectory: true)
        private static var cached: WKContentRuleList?
        private static var loading = false
        private static var waiters: [(WKContentRuleList?) -> Void] = []

        static func load(_ completion: @escaping (WKContentRuleList?) -> Void) {
            if let cached {
                completion(cached)
                return
            }
            waiters.append(completion)
            guard !loading else { return }
            loading = true
            guard let store = WKContentRuleListStore(url: storeURL) ?? WKContentRuleListStore.default() else {
                finish(nil)
                return
            }
            store.lookUpContentRuleList(forIdentifier: HardenedStaticWebView.contentRuleListID) { list, _ in
                if let list {
                    finish(list)
                    return
                }
                store.compileContentRuleList(
                    forIdentifier: HardenedStaticWebView.contentRuleListID,
                    encodedContentRuleList: HardenedStaticWebView.contentRuleListJSON
                ) { compiled, _ in
                    finish(compiled)
                }
            }
        }

        private static func finish(_ list: WKContentRuleList?) {
            cached = list
            loading = false
            let callbacks = waiters
            waiters.removeAll(keepingCapacity: false)
            for cb in callbacks {
                cb(list)
            }
        }
    }

    static func hardenedHTML(_ raw: Data) -> Data {
        let meta = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(contentSecurityPolicy)\">"
        let text = String(decoding: raw, as: UTF8.self)
        var index = text.startIndex
        if text[index...].hasPrefix("\u{feff}") {
            index = text.index(after: index)
        }
        func skipIgnorable(_ i: inout String.Index) {
            while i < text.endIndex {
                let slice = text[i...]
                if let first = slice.first, first.isWhitespace {
                    i = text.index(after: i)
                } else if slice.hasPrefix("<!--"), let end = slice.range(of: "-->") {
                    i = end.upperBound
                } else {
                    break
                }
            }
        }
        skipIgnorable(&index)
        if text[index...].lowercased().hasPrefix("<!doctype"), let close = text[index...].firstIndex(of: ">") {
            index = text.index(after: close)
            skipIgnorable(&index)
        }
        if text[index...].lowercased().hasPrefix("<html") {
            let afterTag = text.index(index, offsetBy: 5, limitedBy: text.endIndex) ?? text.endIndex
            if afterTag == text.endIndex || text[afterTag].isWhitespace || text[afterTag] == ">" {
                if let close = text[index...].firstIndex(of: ">") {
                    index = text.index(after: close)
                }
            }
        }
        var out = String()
        out.reserveCapacity(text.count + meta.count)
        out.append(contentsOf: text[..<index])
        out.append(meta)
        out.append(contentsOf: text[index...])
        return Data(out.utf8)
    }

    @MainActor
    final class Policy: NSObject, WKNavigationDelegate, WKUIDelegate {
        var finish: (() -> Void)?

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish?() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish?() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish?() }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            let allowed = navigationAction.targetFrame?.isMainFrame == true &&
                navigationAction.request.url?.absoluteString == "about:blank" &&
                navigationAction.navigationType == .other
            decisionHandler(allowed ? .allow : .cancel)
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            nil
        }
    }

    func makeCoordinator() -> Policy {
        let policy = Policy()
        policy.finish = onLoaded
        return policy
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.mediaTypesRequiringUserActionForPlayback = .all

        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsLinkPreview = false
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .systemBackground

        let payload = isSVG ? data : Self.hardenedHTML(data)
        let mime = isSVG ? "image/svg+xml" : "text/html"
        RuleCache.load { [weak view] list in
            guard let view, view.navigationDelegate != nil else { return }
            guard let list else {
                view.loadHTMLString("Safe preview unavailable. Download to view.", baseURL: nil)
                return
            }
            view.configuration.userContentController.add(list)
            view.load(payload, mimeType: mime, characterEncodingName: "utf-8", baseURL: URL(string: "about:blank")!)
        }
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Policy) {
        uiView.stopLoading()
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
    }
}

struct PDFPreviewContainer: UIViewRepresentable {
    let document: PDFDocument

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .secondarySystemBackground
        view.document = document
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {
        if uiView.document !== document {
            uiView.document = document
        }
    }
}

struct ZoomableImagePreview: View {
    let image: UIImage
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var saveToast: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(
                            width: max(geo.size.width, geo.size.width * scale),
                            height: max(geo.size.height, geo.size.height * scale)
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(.spring(response: 0.25)) {
                                scale = scale > 1.2 ? 1.0 : 2.5
                                lastScale = scale
                            }
                        }
                }
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            scale = min(max(0.75, lastScale * value), 6.0)
                        }
                        .onEnded { _ in
                            scale = min(max(1.0, scale), 6.0)
                            lastScale = scale
                        }
                )
            }

            HStack(spacing: 14) {
                Button {
                    withAnimation { scale = max(1.0, scale / 1.5); lastScale = scale }
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                }
                Button("\(Int(scale * 100))%") {
                    withAnimation { scale = 1.0; lastScale = 1.0 }
                }
                .monospacedDigit()
                Button {
                    withAnimation { scale = min(6.0, scale * 1.5); lastScale = scale }
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                }
                Divider().frame(height: 16)
                Button {
                    saveToPhotos()
                } label: {
                    Label("Save", systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.medium))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.bottom, 16)

            if let saveToast {
                Text(saveToast)
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.bottom, 70)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }

    private func saveToPhotos() {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor in
                    showToast("Photos permission required")
                }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { success, error in
                Task { @MainActor in
                    if success {
                        showToast("Saved to Photos")
                    } else {
                        showToast(error?.localizedDescription ?? "Could not save photo")
                    }
                }
            }
        }
    }

    @MainActor
    private func showToast(_ text: String) {
        withAnimation { saveToast = text }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { saveToast = nil }
        }
    }
}

struct HighlightedCodePreview: View {
    let text: String
    let filename: String
    @State private var wrapLines = true
    @State private var copied = false

    private var lines: [String] {
        text.components(separatedBy: .newlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(lines.count) lines")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    wrapLines.toggle()
                } label: {
                    Label(wrapLines ? "Wrap" : "No Wrap", systemImage: "text.word.spacing")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    UIPasteboard.general.string = text
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)

            ScrollView(wrapLines ? [.vertical] : [.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(idx + 1)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .frame(minWidth: 32, alignment: .trailing)
                                .monospacedDigit()
                            Text(colorizedLine(line))
                                .font(.system(size: 13, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(12)
            }
        }
    }

    private func colorizedLine(_ line: String) -> AttributedString {
        var attr = AttributedString(line)
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("//") || trimmed.hasPrefix("#") || trimmed.hasPrefix("--") {
            attr.foregroundColor = .secondary
            return attr
        }
        let keywords = ["func ", "struct ", "class ", "enum ", "let ", "var ", "import ", "return ", "guard ", "if ", "else ", "async ", "await ", "try ", "def ", "from ", "const ", "export ", "type "]
        for kw in keywords {
            var searchStart = attr.startIndex
            while let range = attr[searchStart...].range(of: kw) {
                attr[range].foregroundColor = .accentColor
                searchStart = range.upperBound
            }
        }
        return attr
    }
}

struct ShareSheetView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
