import PhotosUI
import RelayCore
import SwiftUI
import UniformTypeIdentifiers

struct TerminalWorkspaceScreen: View {
    @Bindable var store: RelayAppStore
    let session: MobileSessionInstance
    let onDismiss: () -> Void

    @State private var proxy = TerminalViewControllerProxy()
    @State private var ctrlState: ModifierLatchState = .off
    @State private var altState: ModifierLatchState = .off
    @State private var showFilesDrawer = false
    @State private var showUploadSheet = false
    @State private var showFileImporter = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var previewItem: MobilePreviewItem?
    @State private var previewLoadingPath: String?
    @State private var statusToast: String?
    @State private var showShareSheet = false
    @State private var shareItems: [Any] = []

    private var theme: RelayThemeSpec { store.currentTheme }

    private var host: IOSHostProfile? {
        store.hosts.first { $0.id == session.hostID }
    }

    var body: some View {
        VStack(spacing: 0) {
            topStatusBar
                .gesture(
                    DragGesture(minimumDistance: 36, coordinateSpace: .local)
                        .onEnded { value in
                            let dx = value.translation.width
                            let dy = abs(value.translation.height)
                            guard dy < 40 else { return }
                            if dx > 50 {
                                switchAdjacentSession(delta: -1)
                            } else if dx < -50 {
                                switchAdjacentSession(delta: 1)
                            }
                        }
                )

            if session.isDemo {
                demoBanner
            }

            if case .disconnected(let reason) = session.state {
                reconnectBanner(reason: reason)
            } else if case .reconnecting(let attempt) = session.state {
                reconnectingBanner(attempt: attempt)
            }

            ZStack(alignment: .top) {
                RelayTerminalRepresentable(
                    session: session,
                    theme: theme,
                    fontSize: store.fontSize,
                    improveContrast: store.improveContrast,
                    proxy: proxy,
                    onSendBytes: sendBytesToSession,
                    onResize: { cols, rows in
                        session.ptyChannel?.resize(cols: cols, rows: rows)
                    },
                    onPinchFontScale: { newSize in
                        store.fontSize = newSize
                    },
                    onTapFilePath: { path in
                        openPathPreview(path)
                    },
                    onTitleUpdate: { title in
                        if RelayRecoveryRules.matchesMismatchNonce(title, expected: session.mismatchNonce) {
                            session.mismatchSeen = true
                            return
                        }
                        let live = RelaySession.liveTitle(title, program: session.session.program)
                        if session.session.taskTitle != live {
                            session.session.taskTitle = live
                        }
                    },
                    onDirectoryUpdate: { dir in
                        if let dir, !dir.isEmpty {
                            session.currentDirectory = dir
                        }
                    },
                    onResetTransientModifiers: {
                        if ctrlState == .sticky {
                            ctrlState = .off
                            proxy.ctrlState = .off
                        }
                        if altState == .sticky {
                            altState = .off
                            proxy.altState = .off
                        }
                    }
                )
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .background(theme.bgColor)

                if let loadingPath = previewLoadingPath {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text((loadingPath as NSString).lastPathComponent)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 10)
                }

                if let toast = statusToast {
                    Text(toast)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 10)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.bgColor)

            TerminalAccessoryBarView(
                keys: store.accessoryPreferences.enabledKeys,
                collapsed: Binding(
                    get: { store.accessoryPreferences.collapsed },
                    set: { store.accessoryPreferences.collapsed = $0 }
                ),
                ctrlState: ctrlState,
                altState: altState,
                isDarkTheme: theme.dark,
                onTapKey: handleAccessoryKey,
                onDoubleTapCtrl: {
                    ctrlState = (ctrlState == .locked) ? .off : .locked
                    proxy.ctrlState = ctrlState
                }
            )
        }
        .background(theme.bgColor.ignoresSafeArea())
        .preferredColorScheme(theme.dark ? .dark : .light)
        .sheet(isPresented: $showFilesDrawer) {
            NavigationStack {
                RemoteFileBrowserView(
                    store: store,
                    lockedSession: session,
                    initialPath: session.currentDirectory.isEmpty ? "." : session.currentDirectory
                )
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(store.tr("Done")) { showFilesDrawer = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $previewItem) { item in
            MobileFilePreviewSheet(
                item: item,
                onShare: { url in
                    shareItems = [url]
                    showShareSheet = true
                }
            )
        }
        .sheet(isPresented: $showShareSheet) {
            ShareSheetView(items: shareItems)
        }
        .sheet(
            item: Binding(
                get: { store.pendingHostKeyChallenge },
                set: { if $0 == nil && store.pendingHostKeyChallenge != nil {
                    store.resolveHostKeyChallenge(accept: false)
                } }
            )
        ) { challenge in
            HostKeyVerificationSheet(challenge: challenge) { accepted in
                store.resolveHostKeyChallenge(accept: accepted)
            }
            .interactiveDismissDisabled(true)
        }
        .confirmationDialog("Upload to Remote Server", isPresented: $showUploadSheet) {
            Button("Choose File from Files App") {
                showFileImporter = true
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Uploaded files are saved to ~/.local/share/relay/uploads and their path is inserted into the terminal.")
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                uploadLocalFile(url)
            }
        }
        .onAppear {
            store.reconnectOnEnter(session.id)
        }
        .onChange(of: session.id) { _, newID in
            store.reconnectOnEnter(newID)
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await uploadRawData(data, filename: "photo-\(Int(Date().timeIntervalSince1970)).jpg")
                }
                selectedPhotoItem = nil
            }
        }
    }

    // MARK: - Compact Top Bar

    private var topStatusBar: some View {
        HStack(spacing: 10) {
            Button {
                onDismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(Color.primary.opacity(0.08), in: Circle())
            }
            .accessibilityLabel("Back to Sessions")

            Menu {
                ForEach(store.sessions) { item in
                    Button {
                        store.openOrActivateSession(item)
                    } label: {
                        HStack {
                            Text("\(item.session.displayName) · \(item.hostName)")
                            if item.id == session.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    Circle()
                        .fill(session.state.badgeColor)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(session.session.displayName)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(session.session.kind.rawValue)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.accentColor.opacity(0.18), in: Capsule())
                        }
                        Text(session.hostName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(theme.fgColor)
            }

            Spacer(minLength: 4)

            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                Image(systemName: "photo.badge.plus")
                    .font(.system(size: 16))
                    .frame(width: 34, height: 34)
            }
            .accessibilityLabel("Upload photo")

            Button {
                showFilesDrawer = true
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 16))
                    .frame(width: 34, height: 34)
            }
            .accessibilityLabel("Open remote files")
        }
        .foregroundStyle(theme.fgColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.bgColor)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.25)
        }
    }

    private var demoBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.caption2)
            Text("Local Demo Sandbox · Tap any path to preview")
                .font(.caption2.weight(.medium))
                .lineLimit(1)
            Spacer()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color.accentColor.opacity(0.9))
    }

    private func reconnectBanner(reason: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.exclamationmark")
            Text(reason ?? store.tr("Disconnected"))
                .font(.caption)
                .lineLimit(1)
            Spacer()
            Button(store.tr("Reconnect")) {
                store.reconnect(session)
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.red.opacity(0.16))
    }

    private func reconnectingBanner(attempt: Int) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.mini)
            Text("Reconnecting (attempt \(attempt))…")
                .font(.caption)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.18))
    }

    // MARK: - Actions

    private func sendBytesToSession(_ data: Data) {
        if session.isDemo {
            session.demoShell?.receiveInput(data)
        } else {
            session.ptyChannel?.send(data)
        }
    }

    private func handleAccessoryKey(_ key: TerminalAccessoryKey) {
        switch key {
        case .ctrl:
            ctrlState = (ctrlState == .off) ? .sticky : .off
            proxy.ctrlState = ctrlState
        case .alt:
            altState = (altState == .off) ? .sticky : .off
            proxy.altState = altState
        case .paste:
            proxy.pasteClipboard()
        case .upload:
            showUploadSheet = true
        case .hideKeyboard:
            proxy.dismissKeyboard()
        default:
            if var bytes = key.rawBytes {
                if altState != .off && bytes.first != 0x1B {
                    bytes.insert(0x1B, at: 0)
                }
                sendBytesToSession(Data(bytes))
                if ctrlState == .sticky { ctrlState = .off; proxy.ctrlState = .off }
                if altState == .sticky { altState = .off; proxy.altState = .off }
            }
        }
    }

    private func switchAdjacentSession(delta: Int) {
        guard store.sessions.count > 1,
              let idx = store.sessions.firstIndex(where: { $0.id == session.id }) else { return }
        let nextIdx = (idx + delta + store.sessions.count) % store.sessions.count
        let next = store.sessions[nextIdx]
        store.openOrActivateSession(next)
    }

    private func openPathPreview(_ path: String) {
        guard let host else { return }
        previewLoadingPath = path
        Task {
            defer { previewLoadingPath = nil }
            do {
                let auth = host.isDemo ? nil : try await store.resolveAuth(for: host)
                let item = try await RemoteFileService.preview(
                    host: host,
                    session: session.session,
                    cwd: session.currentDirectory,
                    path: path,
                    auth: auth,
                    hostKeyEvaluator: store.makeHostKeyEvaluator()
                )
                previewItem = item
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    private func uploadLocalFile(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            showToast("Could not read selected file.")
            return
        }
        let filename = url.lastPathComponent
        Task {
            await uploadRawData(data, filename: filename)
        }
    }

    private func uploadRawData(_ data: Data, filename: String) async {
        guard let host else { return }
        showToast("Uploading \(filename)…")
        do {
            let auth = host.isDemo ? nil : try await store.resolveAuth(for: host)
            let remotePath = try await RemoteFileService.upload(
                host: host,
                data: data,
                filename: filename,
                auth: auth,
                hostKeyEvaluator: store.makeHostKeyEvaluator()
            )
            sendBytesToSession(Data((remotePath + " ").utf8))
            showToast("Uploaded -> \(remotePath)")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func showToast(_ message: String) {
        withAnimation { statusToast = message }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation { statusToast = nil }
        }
    }
}

struct MobileFilePreviewSheet: View {
    let item: MobilePreviewItem
    let onShare: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var webLoading = true

    var body: some View {
        NavigationStack {
            Group {
                switch item.content {
                case .image(let uiImage):
                    ZoomableImagePreview(image: uiImage)
                case .web(let data, let isSVG):
                    ZStack {
                        HardenedStaticWebView(data: data, isSVG: isSVG) {
                            webLoading = false
                        }
                        if webLoading {
                            ProgressView(isSVG ? "Loading SVG…" : "Loading static HTML…")
                        }
                    }
                    .safeAreaInset(edge: .bottom) {
                        Label("Static preview · Scripts and external resources blocked", systemImage: "lock.shield")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background(.bar)
                    }
                case .pdf(let doc):
                    PDFPreviewContainer(document: doc)
                case .text(let text):
                    HighlightedCodePreview(text: text, filename: item.filename)
                case .binaryFallback:
                    ContentUnavailableView(
                        "Preview Unavailable",
                        systemImage: "doc.zipper",
                        description: Text("Use Share to open or save \(item.filename) in Files.")
                    )
                }
            }
            .navigationTitle(item.filename)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
                if let exportURL = item.exportURL {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            onShare(exportURL)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share or Save to Files")
                    }
                }
            }
        }
    }
}
