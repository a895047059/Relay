import RelayCore
import SwiftUI

struct SessionsTabView: View {
    @Bindable var store: RelayAppStore
    @State private var searchText = ""
    @State private var sortByRecent = true
    @State private var showNewSessionSheet = false
    @State private var sessionToDelete: MobileSessionInstance?

    private var filteredSessions: [MobileSessionInstance] {
        let base = store.sessions.filter { item in
            guard !searchText.isEmpty else { return true }
            return item.session.displayName.localizedCaseInsensitiveContains(searchText)
                || item.session.name.localizedCaseInsensitiveContains(searchText)
                || item.hostName.localizedCaseInsensitiveContains(searchText)
                || item.session.kind.rawValue.localizedCaseInsensitiveContains(searchText)
        }
        if sortByRecent {
            return base.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
        }
        return base.sorted {
            if $0.hostName != $1.hostName {
                return $0.hostName.localizedCaseInsensitiveCompare($1.hostName) == .orderedAscending
            }
            return $0.session.displayName.localizedCaseInsensitiveCompare($1.session.displayName) == .orderedAscending
        }
    }

    private var groupedHostNames: [String] {
        var order: [String] = []
        for s in filteredSessions where !order.contains(s.hostName) {
            order.append(s.hostName)
        }
        return order
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.sessions.isEmpty {
                    emptyStateView
                } else {
                    sessionFeedView
                }
            }
            .navigationTitle(store.tr("Remote Sessions"))
            .searchable(text: $searchText, prompt: store.tr("Search sessions or servers"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if store.isDemoWorkspaceActive {
                        Menu {
                            Button(role: .destructive) {
                                store.exitDemoWorkspace()
                            } label: {
                                Label("Exit Demo Workspace", systemImage: "xmark.circle")
                            }
                        } label: {
                            Label("Demo", systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.15), in: Capsule())
                        }
                    } else {
                        Button {
                            store.enterDemoWorkspace()
                        } label: {
                            Label("Demo", systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                        }
                        .accessibilityLabel("Try Demo Workspace")
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !store.sessions.isEmpty {
                        Button {
                            sortByRecent.toggle()
                        } label: {
                            Image(systemName: sortByRecent ? "clock.arrow.circlepath" : "rectangle.3.group")
                        }
                        .accessibilityLabel(sortByRecent ? "Sort by Host" : "Sort by Recent")
                    }

                    Button {
                        showNewSessionSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New Session")
                }
            }
            .sheet(isPresented: $showNewSessionSheet) {
                NewSessionSheet(store: store)
            }
            .confirmationDialog(
                store.tr("Delete remote session?"),
                isPresented: Binding(
                    get: { sessionToDelete != nil },
                    set: { if !$0 { sessionToDelete = nil } }
                ),
                presenting: sessionToDelete
            ) { target in
                Button(store.tr("Delete Remote Session"), role: .destructive) {
                    Task { await store.deleteRemoteSession(target) }
                }
                Button(store.tr("Cancel"), role: .cancel) {}
            } message: { target in
                Text("Stop and remove \(target.session.kind.rawValue) session “\(target.session.name)” on \(target.hostName)?")
            }
        }
    }

    // MARK: - Empty State with Prominent Demo Entry (App Store 2.1 Friendly)

    private var emptyStateView: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 12) {
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 46))
                        .foregroundStyle(.white)
                        .frame(width: 84, height: 84)
                        .background(
                            LinearGradient(
                                colors: [Color(red: 0.33, green: 0.31, blue: 0.98), Color(red: 0.45, green: 0.22, blue: 1.0)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                        )
                        .shadow(color: Color.accentColor.opacity(0.32), radius: 14, y: 6)

                    Text("Relay")
                        .font(.title.bold())
                    Text("Persistent SSH, ZMX & tmux sessions designed for one-handed mobile control.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .padding(.top, 28)

                // Prominent Demo Sandbox Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Try Demo Workspace", systemImage: "sparkles")
                            .font(.headline)
                            .foregroundStyle(Color.accentColor)
                        Spacer()
                        Text("Offline Sandbox")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                    Text("Explore an interactive simulated terminal, remote file browser, image/PDF/HTML previews, and 12 themes without setting up an SSH server.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Button {
                        store.enterDemoWorkspace()
                    } label: {
                        HStack {
                            Image(systemName: "play.fill")
                            Text("Try Demo Workspace")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("relay.tryDemoButton")
                }
                .padding(16)
                .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 16)

                // Direct Server Connection Card
                VStack(alignment: .leading, spacing: 10) {
                    Label("Connect Your Server", systemImage: "server.rack")
                        .font(.headline)
                    Text("Add an SSH host with password or OpenSSH private key (or generate a native Ed25519 key pair in Keychain).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        store.selectedTab = .servers
                    } label: {
                        Text("Go to Servers")
                            .fontWeight(.medium)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(16)
                .background(.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 32)
        }
    }

    // MARK: - Grouped Session Cards Feed

    private var sessionFeedView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if !store.isNetworkSatisfied {
                    HStack(spacing: 8) {
                        Image(systemName: "wifi.slash")
                        Text("Network offline — sessions will auto-reconnect when connection returns.")
                            .font(.caption)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16)
                }

                ForEach(groupedHostNames, id: \.self) { hostName in
                    let hostSessions = filteredSessions.filter { $0.hostName == hostName }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: hostSessions.first?.isDemo == true ? "sparkles" : "server.rack")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(hostName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(hostSessions.count)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 4)

                        ForEach(hostSessions) { item in
                            SessionCardView(
                                store: store,
                                item: item,
                                onOpen: {
                                    store.openOrActivateSession(item)
                                },
                                onReconnect: { store.reconnect(item) },
                                onDisconnect: { store.disconnect(item) },
                                onClose: { store.closeLocalSession(item) },
                                onDeleteRemote: { sessionToDelete = item }
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.vertical, 12)
        }
    }
}

private struct SessionCardView: View {
    let store: RelayAppStore
    let item: MobileSessionInstance
    let onOpen: () -> Void
    let onReconnect: () -> Void
    let onDisconnect: () -> Void
    let onClose: () -> Void
    let onDeleteRemote: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    // Fixed-width status indicator slot prevents title jitter when toggling running/idle
                    ZStack {
                        if item.activity == .running && item.state.isLive {
                            RunningBarsView()
                                .foregroundStyle(Color.green)
                        } else {
                            Circle()
                                .fill(item.state.badgeColor)
                                .frame(width: 9, height: 9)
                        }
                    }
                    .frame(width: 14, height: 14)

                    Text(item.session.displayName)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if item.hasUnread {
                        Circle()
                            .fill(Color.yellow)
                            .frame(width: 8, height: 8)
                            .accessibilityLabel("Unread output")
                    }

                    Spacer(minLength: 4)

                    Text(item.session.kind.rawValue)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            item.session.kind == .zmx
                                ? Color.purple.opacity(0.16)
                                : Color.accentColor.opacity(0.15),
                            in: Capsule()
                        )
                        .foregroundStyle(item.session.kind == .zmx ? Color.purple : Color.accentColor)

                    Menu {
                        Button { onOpen() } label: {
                            Label(store.tr("Open Session"), systemImage: "terminal")
                        }
                        Button { onReconnect() } label: {
                            Label(store.tr("Reconnect"), systemImage: "arrow.clockwise")
                        }
                        if item.state.isLive && !item.isDemo {
                            Button { onDisconnect() } label: {
                                Label(store.tr("Disconnect and Keep Session"), systemImage: "pause.circle")
                            }
                        }
                        Button { onClose() } label: {
                            Label("Close Card", systemImage: "xmark.circle")
                        }
                        Divider()
                        Button(role: .destructive) { onDeleteRemote() } label: {
                            Label(store.tr("Delete Remote Session…"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                    }
                    .onTapGesture {} // prevent outer button trigger
                }

                // Live status + preview snippet
                if !item.previewLines.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(item.previewLines.suffix(2).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // Footer metadata row
                HStack(spacing: 8) {
                    if let status = item.statusLabel {
                        Text(store.tr(status))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                (status == "Needs reply" ? Color.orange : Color.green).opacity(0.16),
                                in: Capsule()
                            )
                            .foregroundStyle(status == "Needs reply" ? Color.orange : Color.green)
                    }

                    Text(item.session.name)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer()

                    Text(RelaySessionIdle.label(Date().timeIntervalSince(item.lastActivityAt), language: store.language))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct NewSessionSheet: View {
    @Bindable var store: RelayAppStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedHostID: String = ""
    @State private var sessionName: String = ""
    @State private var suggestedName: String = ""
    @State private var kind: RelaySessionKind = .zmx

    private var trimmedName: String {
        sessionName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var effectiveName: String {
        trimmedName.isEmpty ? suggestedName : trimmedName
    }

    private var effectiveHostID: String {
        selectedHostID.isEmpty ? (store.sortedHosts.first?.id ?? "") : selectedHostID
    }

    private func existingNames(for hostID: String) -> Set<String> {
        var used = Set<String>()
        if let inv = store.inventories[hostID] {
            for entry in inv.entries { used.insert(entry.name) }
        }
        for s in store.sessions where s.hostID == hostID {
            used.insert(s.session.name)
        }
        return used
    }

    private var isDuplicate: Bool {
        guard kind != .plain, !effectiveName.isEmpty else { return false }
        let hostID = effectiveHostID
        let inInventory = store.inventories[hostID]?.entries.contains(where: { $0.kind == kind && $0.name == effectiveName }) ?? false
        let inOpen = store.sessions.contains(where: { $0.hostID == hostID && $0.session.kind == kind && $0.session.name == effectiveName })
        return inInventory || inOpen
    }

    private func assignRandomName(overwrite: Bool) {
        let next = RelaySession.randomName(excluding: existingNames(for: effectiveHostID))
        suggestedName = next
        if overwrite || trimmedName.isEmpty {
            sessionName = next
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if store.hosts.isEmpty {
                    Section {
                        Text("No servers added yet. Add a server or try the Demo Workspace first.")
                            .foregroundStyle(.secondary)
                        Button("Try Demo Workspace") {
                            store.enterDemoWorkspace()
                            dismiss()
                        }
                    }
                } else {
                    Section("Server") {
                        Picker("Host", selection: $selectedHostID) {
                            ForEach(store.sortedHosts) { host in
                                Text("\(host.name) (\(host.endpoint))").tag(host.id)
                            }
                        }
                        .onChange(of: selectedHostID) { _, newHostID in
                            let used = existingNames(for: newHostID)
                            if suggestedName.isEmpty || used.contains(suggestedName) {
                                let wasUsingSuggested = trimmedName.isEmpty || trimmedName == suggestedName
                                assignRandomName(overwrite: wasUsingSuggested)
                            }
                        }
                    }
                    Section("Session") {
                        Picker("Mode", selection: $kind) {
                            Text("ZMX (Recommended)").tag(RelaySessionKind.zmx)
                            Text("tmux").tag(RelaySessionKind.tmux)
                            Text("Plain SSH").tag(RelaySessionKind.plain)
                        }
                        if kind != .plain {
                            HStack {
                                TextField(suggestedName.isEmpty ? "Session name" : suggestedName, text: $sessionName)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                Button {
                                    assignRandomName(overwrite: true)
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(store.tr("Refresh"))
                            }
                            if isDuplicate {
                                Text(store.tr("A session with this name already exists. Open it from the list."))
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                }
            }
            .navigationTitle("New Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(store.tr("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Connect") {
                        if let host = store.hosts.first(where: { $0.id == selectedHostID }) ?? store.sortedHosts.first {
                            store.createQuickSession(on: host, name: effectiveName, kind: kind)
                            dismiss()
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(store.hosts.isEmpty || (kind != .plain && (!RelaySession.validName(effectiveName, for: kind) || isDuplicate)))
                }
            }
            .onAppear {
                if selectedHostID.isEmpty {
                    selectedHostID = store.sortedHosts.first?.id ?? ""
                }
                if suggestedName.isEmpty {
                    assignRandomName(overwrite: false)
                }
            }
        }
    }
}
