import PhotosUI
import RelayCore
import SwiftUI
import UniformTypeIdentifiers

struct FilesTabView: View {
    @Bindable var store: RelayAppStore

    var body: some View {
        NavigationStack {
            RemoteFileBrowserView(store: store, lockedSession: nil, initialPath: ".")
                .navigationTitle(store.tr("Remote Files"))
        }
    }
}

/// Reusable remote file browser used both in the bottom `Files` tab and inside the Terminal Files drawer.
struct RemoteFileBrowserView: View {
    @Bindable var store: RelayAppStore
    let lockedSession: MobileSessionInstance?
    let initialPath: String

    @State private var selectedSessionID: String = ""
    @State private var currentPath: String = "."
    @State private var entries: [RemoteFileEntry] = []
    @State private var filterText: String = ""
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var previewItem: MobilePreviewItem?
    @State private var loadingPreviewName: String?
    @State private var showFileImporter = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var shareItems: [Any] = []
    @State private var showShareSheet = false
    @State private var uploadToast: String?

    private var activeSession: MobileSessionInstance? {
        if let lockedSession { return lockedSession }
        return store.sessions.first { $0.id == selectedSessionID } ?? store.sessions.first
    }

    private var activeHost: IOSHostProfile? {
        guard let session = activeSession else { return nil }
        return store.hosts.first { $0.id == session.hostID }
    }

    private var visibleEntries: [RemoteFileEntry] {
        guard !filterText.isEmpty else { return entries }
        return entries.filter { $0.name.localizedCaseInsensitiveContains(filterText) }
    }

    var body: some View {
        Group {
            if let session = activeSession, let host = activeHost {
                VStack(spacing: 0) {
                    if lockedSession == nil && store.sessions.count > 1 {
                        sessionPickerBar
                    }
                    pathBar(session: session, host: host)

                    if let uploadToast {
                        Text(uploadToast)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background(Color.green.opacity(0.14))
                    }

                    if isLoading && entries.isEmpty {
                        ProgressView("Loading remote directory…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let errorMessage {
                        ContentUnavailableView {
                            Label("Could Not Load Files", systemImage: "exclamationmark.triangle")
                        } description: {
                            Text(errorMessage)
                        } actions: {
                            Button("Retry") {
                                Task { await loadListing(path: currentPath) }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    } else {
                        List {
                            ForEach(visibleEntries) { entry in
                                fileRow(entry, host: host, session: session)
                            }
                        }
                        .listStyle(.plain)
                        .refreshable {
                            await loadListing(path: currentPath)
                        }
                    }
                }
                .searchable(text: $filterText, prompt: "Filter files")
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            Image(systemName: "photo.badge.plus")
                        }
                        .accessibilityLabel("Upload photo")

                        Button {
                            showFileImporter = true
                        } label: {
                            Image(systemName: "arrow.up.doc")
                        }
                        .accessibilityLabel("Upload file")
                    }
                }
                .overlay {
                    if let name = loadingPreviewName {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Previewing \(name)…").font(.subheadline)
                        }
                        .padding(16)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .task(id: session.id) {
                    await loadListing(path: currentPath)
                    let args = ProcessInfo.processInfo.arguments
                    if let idx = args.firstIndex(of: "-relay-preview"), idx + 1 < args.count, previewItem == nil {
                        let targetPath = args[idx + 1]
                        await openPreview(path: targetPath, name: (targetPath as NSString).lastPathComponent)
                    }
                }
            } else {
                ContentUnavailableView {
                    Label("No Connected Session", systemImage: "folder.badge.questionmark")
                } description: {
                    Text("Open a server session or enter the Demo Workspace to browse and preview remote files.")
                } actions: {
                    Button("Try Demo Workspace") {
                        store.enterDemoWorkspace(switchTab: false)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .sheet(item: $previewItem) { item in
            MobileFilePreviewSheet(item: item) { url in
                shareItems = [url]
                showShareSheet = true
            }
        }
        .sheet(isPresented: $showShareSheet) {
            ShareSheetView(items: shareItems)
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    Task { await uploadData(data, filename: url.lastPathComponent) }
                }
            }
        }
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await uploadData(data, filename: "photo-\(Int(Date().timeIntervalSince1970)).jpg")
                }
                selectedPhotoItem = nil
            }
        }
        .onAppear {
            currentPath = initialPath
            if selectedSessionID.isEmpty {
                selectedSessionID = lockedSession?.id ?? store.sessions.first?.id ?? ""
            }
        }
    }

    private var sessionPickerBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.sessions) { s in
                    let isSelected = s.id == activeSession?.id
                    Button {
                        selectedSessionID = s.id
                        currentPath = s.currentDirectory.isEmpty ? "." : s.currentDirectory
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(s.state.badgeColor).frame(width: 7, height: 7)
                            Text("\(s.session.displayName)")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.14), in: Capsule())
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private func pathBar(session: MobileSessionInstance, host: IOSHostProfile) -> some View {
        HStack(spacing: 8) {
            Button {
                let parent = (currentPath as NSString).deletingLastPathComponent
                let target = parent.isEmpty ? "/" : parent
                Task { await loadListing(path: target) }
            } label: {
                Image(systemName: "arrow.up.left")
                    .font(.caption.weight(.semibold))
                    .frame(width: 28, height: 28)
                    .background(Color.secondary.opacity(0.14), in: Circle())
            }
            .disabled(currentPath == "/" || currentPath == ".")
            .accessibilityLabel("Parent directory")

            Text(currentPath)
                .font(.caption.monospaced())
                .lineLimit(1)
                .truncationMode(.head)
                .foregroundStyle(.secondary)

            Spacer()

            if host.isDemo {
                Text("Demo")
                    .font(.caption2.bold())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func fileRow(_ entry: RemoteFileEntry, host: IOSHostProfile, session: MobileSessionInstance) -> some View {
        let fullPath = currentPath.hasSuffix("/") ? currentPath + entry.name : currentPath + "/" + entry.name
        return Button {
            if entry.isFolder {
                Task { await loadListing(path: fullPath) }
            } else {
                Task { await openPreview(path: fullPath, name: entry.name) }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: iconName(for: entry))
                    .font(.system(size: 20))
                    .foregroundStyle(iconColor(for: entry))
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        if !entry.isFolder {
                            Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if entry.modified > 0 {
                            Text(Date(timeIntervalSince1970: TimeInterval(entry.modified)).formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                Spacer()

                if entry.isFolder {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 3)
        }
        .swipeActions(edge: .trailing) {
            if !entry.isFolder {
                Button {
                    Task { await downloadAndShare(path: fullPath) }
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .tint(.accentColor)
            }
        }
    }

    private func iconName(for entry: RemoteFileEntry) -> String {
        if entry.isFolder { return "folder.fill" }
        switch RelayPreviewKind.kind(for: entry.name) {
        case .image: return "photo.fill"
        case .svg: return "scribble.variable"
        case .html: return "safari.fill"
        case .pdf: return "doc.richtext.fill"
        case .text: return "doc.text.fill"
        case .quick, nil: return "doc.fill"
        }
    }

    private func iconColor(for entry: RemoteFileEntry) -> Color {
        if entry.isFolder { return .blue }
        switch RelayPreviewKind.kind(for: entry.name) {
        case .image: return .pink
        case .svg: return .purple
        case .html: return .orange
        case .pdf: return .red
        case .text: return .teal
        case .quick, nil: return .secondary
        }
    }

    // MARK: - Operations

    private func loadListing(path: String) async {
        guard let session = activeSession, let host = activeHost else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let auth = host.isDemo ? nil : try await store.resolveAuth(for: host)
            let listing = try await RemoteFileService.browse(
                host: host,
                session: session.session,
                cwd: session.currentDirectory,
                path: path,
                auth: auth,
                hostKeyEvaluator: store.makeHostKeyEvaluator()
            )
            currentPath = listing.path
            entries = listing.entries
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openPreview(path: String, name: String) async {
        guard let session = activeSession, let host = activeHost else { return }
        loadingPreviewName = name
        defer { loadingPreviewName = nil }
        do {
            let auth = host.isDemo ? nil : try await store.resolveAuth(for: host)
            previewItem = try await RemoteFileService.preview(
                host: host,
                session: session.session,
                cwd: session.currentDirectory,
                path: path,
                auth: auth,
                hostKeyEvaluator: store.makeHostKeyEvaluator()
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func downloadAndShare(path: String) async {
        guard let session = activeSession, let host = activeHost else { return }
        loadingPreviewName = (path as NSString).lastPathComponent
        defer { loadingPreviewName = nil }
        do {
            let auth = host.isDemo ? nil : try await store.resolveAuth(for: host)
            let url = try await RemoteFileService.download(
                host: host,
                session: session.session,
                cwd: session.currentDirectory,
                path: path,
                auth: auth,
                hostKeyEvaluator: store.makeHostKeyEvaluator()
            )
            shareItems = [url]
            showShareSheet = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func uploadData(_ data: Data, filename: String) async {
        guard let host = activeHost else { return }
        uploadToast = "Uploading \(filename)…"
        do {
            let auth = host.isDemo ? nil : try await store.resolveAuth(for: host)
            let remotePath = try await RemoteFileService.upload(
                host: host,
                data: data,
                filename: filename,
                auth: auth,
                hostKeyEvaluator: store.makeHostKeyEvaluator()
            )
            uploadToast = "Uploaded -> \(remotePath)"
            Task {
                try? await Task.sleep(for: .seconds(3))
                uploadToast = nil
            }
        } catch {
            uploadToast = error.localizedDescription
        }
    }
}
