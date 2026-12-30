import RelayCore
import SwiftUI
import UniformTypeIdentifiers

struct ServersTabView: View {
    @Bindable var store: RelayAppStore
    @State private var searchText = ""
    @State private var showAddHost = false
    @State private var editingHost: IOSHostProfile?
    @State private var showKeyManager = false
    @State private var showImportConfig = false
    @State private var selectedHostForSessions: IOSHostProfile?

    private var filteredHosts: [IOSHostProfile] {
        store.sortedHosts.filter { host in
            guard !searchText.isEmpty else { return true }
            return host.name.localizedCaseInsensitiveContains(searchText)
                || host.address.localizedCaseInsensitiveContains(searchText)
                || host.user.localizedCaseInsensitiveContains(searchText)
                || host.group.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var groups: [String] {
        var result: [String] = []
        for h in filteredHosts where !result.contains(h.group) {
            result.append(h.group)
        }
        return result
    }

    var body: some View {
        NavigationStack {
            List {
                if filteredHosts.isEmpty {
                    Section {
                        ContentUnavailableView {
                            Label("No Servers Configured", systemImage: "server.rack")
                        } description: {
                            Text("Add an SSH host, import an SSH config, or try the built-in Demo Workspace.")
                        } actions: {
                            Button("Add Server") { showAddHost = true }
                                .buttonStyle(.borderedProminent)
                            Button("Try Demo Workspace") { store.enterDemoWorkspace() }
                                .buttonStyle(.bordered)
                        }
                    }
                } else {
                    ForEach(groups, id: \.self) { group in
                        Section(group) {
                            ForEach(filteredHosts.filter { $0.group == group }) { host in
                                hostRow(host)
                            }
                        }
                    }
                }
            }
            .navigationTitle(store.tr("Servers"))
            .searchable(text: $searchText, prompt: "Search servers or groups")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showKeyManager = true
                    } label: {
                        Label("Keys", systemImage: "key.fill")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showAddHost = true
                        } label: {
                            Label("Add Server Manually", systemImage: "plus.circle")
                        }
                        Button {
                            showImportConfig = true
                        } label: {
                            Label("Import SSH Config Text", systemImage: "doc.text")
                        }
                        Button {
                            showKeyManager = true
                        } label: {
                            Label("Manage SSH Keys", systemImage: "key")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showAddHost) {
                HostEditorSheet(store: store, existing: nil)
            }
            .sheet(item: $editingHost) { host in
                HostEditorSheet(store: store, existing: host)
            }
            .sheet(isPresented: $showKeyManager) {
                SSHKeyManagerSheet(store: store)
            }
            .sheet(isPresented: $showImportConfig) {
                SSHConfigImportSheet(store: store)
            }
            .sheet(item: $selectedHostForSessions) { host in
                HostSessionsDrawerSheet(store: store, host: host)
            }
        }
    }

    private func hostRow(_ host: IOSHostProfile) -> some View {
        let inventory = store.inventories[host.id]
        let isProbing = store.probingHostIDs.contains(host.id)
        let err = store.hostErrors[host.id]

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: host.isDemo ? "sparkles" : (host.isPinned ? "pin.fill" : "server.rack"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(host.isDemo ? Color.accentColor : (host.isPinned ? Color.orange : Color.secondary))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(host.name)
                            .font(.headline)
                        if host.requireBiometrics {
                            Image(systemName: "faceid")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(host.endpoint)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if isProbing {
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        Task { await store.probeHost(host) }
                    } label: {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.subheadline)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("Probe remote sessions on \(host.name)")
                }
            }

            if let inventory {
                HStack(spacing: 8) {
                    if inventory.zmx {
                        Label("ZMX", systemImage: "bolt.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.purple)
                    }
                    if inventory.tmux {
                        Label("tmux", systemImage: "rectangle.split.2x1")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.blue)
                    }
                    Text("\(inventory.entries.count) sessions")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !inventory.platform.isEmpty {
                        Text(inventory.platform)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            if let err {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            selectedHostForSessions = host
            if store.inventories[host.id] == nil {
                Task { await store.probeHost(host) }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if !host.isDemo {
                Button {
                    store.togglePin(for: host)
                } label: {
                    Label(host.isPinned ? "Unpin" : "Pin", systemImage: host.isPinned ? "pin.slash" : "pin")
                }
                .tint(.orange)
            }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                store.deleteHost(host)
            } label: {
                Label("Delete", systemImage: "trash")
            }
            if !host.isDemo {
                Button {
                    editingHost = host
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .tint(.blue)
            }
        }
    }
}

// MARK: - Host Sessions Drawer (Probed ZMX / tmux list + Quick Connect)

private struct HostSessionsDrawerSheet: View {
    @Bindable var store: RelayAppStore
    let host: IOSHostProfile
    @Environment(\.dismiss) private var dismiss
    @State private var newSessionName = ""
    @State private var suggestedName = ""
    @State private var newKind: RelaySessionKind = .zmx

    private var inventory: RelayInventory? { store.inventories[host.id] }
    private var isProbing: Bool { store.probingHostIDs.contains(host.id) }

    private var trimmedName: String {
        newSessionName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var effectiveName: String {
        trimmedName.isEmpty ? suggestedName : trimmedName
    }

    private func existingNames() -> Set<String> {
        var used = Set<String>()
        if let inv = inventory {
            for entry in inv.entries { used.insert(entry.name) }
        }
        for s in store.sessions where s.hostID == host.id {
            used.insert(s.session.name)
        }
        return used
    }

    private var isDuplicate: Bool {
        guard newKind != .plain, !effectiveName.isEmpty else { return false }
        let inInventory = inventory?.entries.contains(where: { $0.kind == newKind && $0.name == effectiveName }) ?? false
        let inOpen = store.sessions.contains(where: { $0.hostID == host.id && $0.session.kind == newKind && $0.session.name == effectiveName })
        return inInventory || inOpen
    }

    private func assignRandomName(overwrite: Bool) {
        let next = RelaySession.randomName(excluding: existingNames())
        suggestedName = next
        if overwrite || trimmedName.isEmpty {
            newSessionName = next
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Server Info") {
                    LabeledContent("Endpoint", value: host.endpoint)
                    if let platform = inventory?.platform, !platform.isEmpty {
                        LabeledContent("Platform", value: platform)
                    }
                    Button {
                        Task { await store.probeHost(host) }
                    } label: {
                        HStack {
                            Label("Refresh Sessions", systemImage: "arrow.clockwise")
                            Spacer()
                            if isProbing { ProgressView().controlSize(.small) }
                        }
                    }
                }

                if let entries = inventory?.entries, !entries.isEmpty {
                    Section("Active Remote Sessions") {
                        ForEach(entries) { entry in
                            Button {
                                store.openSession(host: host, session: entry, create: false, resuming: entry.hasInstanceID)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.displayName)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        Text(entry.detail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(entry.kind.rawValue)
                                        .font(.caption2.bold().monospaced())
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                }
                            }
                        }
                    }
                }

                Section("Start New Session") {
                    Picker("Type", selection: $newKind) {
                        Text("ZMX").tag(RelaySessionKind.zmx)
                        Text("tmux").tag(RelaySessionKind.tmux)
                        Text("Plain SSH").tag(RelaySessionKind.plain)
                    }
                    .pickerStyle(.segmented)

                    if newKind != .plain {
                        HStack {
                            TextField(suggestedName.isEmpty ? "Session name" : suggestedName, text: $newSessionName)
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

                    Button {
                        store.createQuickSession(on: host, name: effectiveName, kind: newKind)
                        dismiss()
                    } label: {
                        Label("Launch Terminal", systemImage: "terminal.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(newKind != .plain && (!RelaySession.validName(effectiveName, for: newKind) || isDuplicate))
                }
            }
            .navigationTitle(host.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                if suggestedName.isEmpty {
                    assignRandomName(overwrite: false)
                }
            }
        }
    }
}

// MARK: - Host Editor Sheet

private struct HostEditorSheet: View {
    @Bindable var store: RelayAppStore
    let existing: IOSHostProfile?
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var address = ""
    @State private var port = "22"
    @State private var user = "root"
    @State private var group = "Servers"
    @State private var isPinned = false
    @State private var authMethod: IOSHostProfile.AuthMethod = .privateKey
    @State private var selectedKeyID: String = ""
    @State private var password = ""
    @State private var requireBiometrics = false

    private var canSave: Bool {
        let portInt = Int(port) ?? 0
        return RelayHost.safe(address.trimmingCharacters(in: .whitespaces))
            && (user.isEmpty || RelayHost.safe(user.trimmingCharacters(in: .whitespaces)))
            && (1...65535).contains(portInt)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Connection") {
                    TextField("Display Name (e.g. Prod API)", text: $name)
                    TextField("Host / IP (e.g. 192.168.1.50)", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    HStack {
                        TextField("Username", text: $user)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Divider()
                        TextField("Port", text: $port)
                            .keyboardType(.numberPad)
                            .frame(width: 72)
                    }
                    TextField("Group (e.g. Production, Home Lab)", text: $group)
                    Toggle("Pin to Top", isOn: $isPinned)
                }

                Section("Authentication (Stored in iOS Keychain)") {
                    Picker("Method", selection: $authMethod) {
                        Text("Private Key").tag(IOSHostProfile.AuthMethod.privateKey)
                        Text("Password").tag(IOSHostProfile.AuthMethod.password)
                    }
                    .pickerStyle(.segmented)

                    if authMethod == .privateKey {
                        if store.sshKeys.isEmpty {
                            Button("Generate Ed25519 Key Pair Now") {
                                if let pair = store.generateEd25519Key(label: "\(name.isEmpty ? "Relay" : name) Key") {
                                    selectedKeyID = pair.metadata.id
                                }
                            }
                        } else {
                            Picker("SSH Key", selection: $selectedKeyID) {
                                ForEach(store.sshKeys) { key in
                                    Text("\(key.label) (\(key.keyType))").tag(key.id)
                                }
                            }
                        }
                    } else {
                        SecureField(existing?.passwordSecretID != nil ? "Leave blank to keep saved password" : "SSH Password", text: $password)
                    }

                    Toggle(isOn: $requireBiometrics) {
                        Label("Require Face ID / Touch ID", systemImage: "faceid")
                    }
                }
            }
            .navigationTitle(existing == nil ? "Add Server" : "Edit Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(store.tr("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        let cleanAddr = address.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let profile = IOSHostProfile(
                            id: existing?.id ?? UUID().uuidString.lowercased(),
                            name: cleanName.isEmpty ? cleanAddr : cleanName,
                            address: cleanAddr,
                            port: Int(port) ?? 22,
                            user: user.trimmingCharacters(in: .whitespacesAndNewlines),
                            group: group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Servers" : group.trimmingCharacters(in: .whitespacesAndNewlines),
                            isPinned: isPinned,
                            authMethod: authMethod,
                            keyID: authMethod == .privateKey ? (selectedKeyID.isEmpty ? store.sshKeys.first?.id : selectedKeyID) : nil,
                            passwordSecretID: existing?.passwordSecretID,
                            requireBiometrics: requireBiometrics,
                            isDemo: false,
                            lastConnectedAt: existing?.lastConnectedAt
                        )
                        store.saveHost(profile, password: password.isEmpty ? nil : password)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                }
            }
            .onAppear {
                if let existing {
                    name = existing.name
                    address = existing.address
                    port = String(existing.port)
                    user = existing.user
                    group = existing.group
                    isPinned = existing.isPinned
                    authMethod = existing.authMethod
                    selectedKeyID = existing.keyID ?? store.sshKeys.first?.id ?? ""
                    requireBiometrics = existing.requireBiometrics
                } else {
                    selectedKeyID = store.sshKeys.first?.id ?? ""
                    requireBiometrics = store.defaultRequireBiometrics
                }
            }
        }
    }
}

// MARK: - SSH Key Manager Sheet (Generate Ed25519 + Import File/Paste + Copy Public Key)

struct SSHKeyManagerSheet: View {
    @Bindable var store: RelayAppStore
    @Environment(\.dismiss) private var dismiss

    @State private var newKeyLabel = "Relay iPhone Ed25519"
    @State private var showPasteImport = false
    @State private var showFileImport = false
    @State private var pastedPEM = ""
    @State private var importLabel = ""
    @State private var importPassphrase = ""
    @State private var importError: String?
    @State private var copiedKeyID: String?

    var body: some View {
        NavigationStack {
            List {
                Section("Generate Native Ed25519 Key Pair") {
                    TextField("Key label", text: $newKeyLabel)
                    Button {
                        if let pair = store.generateEd25519Key(label: newKeyLabel) {
                            UIPasteboard.general.string = pair.publicKeyOpenSSH
                            copiedKeyID = pair.metadata.id
                        }
                    } label: {
                        Label("Generate Ed25519 & Copy Public Key", systemImage: "key.badge.plus")
                    }
                }

                Section("Import Existing OpenSSH Private Key") {
                    Button {
                        showFileImport = true
                    } label: {
                        Label("Import from Files App (.pem / id_ed25519)", systemImage: "folder.badge.plus")
                    }
                    Button {
                        showPasteImport.toggle()
                    } label: {
                        Label("Paste Private Key Text", systemImage: "doc.on.clipboard")
                    }

                    if showPasteImport {
                        TextField("Label", text: $importLabel)
                        TextEditor(text: $pastedPEM)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(height: 110)
                        SecureField("Passphrase (optional)", text: $importPassphrase)
                        if let importError {
                            Text(importError).font(.caption).foregroundStyle(.red)
                        }
                        Button("Save Private Key to Keychain") {
                            do {
                                _ = try store.importPrivateKey(
                                    pem: pastedPEM,
                                    label: importLabel,
                                    passphrase: importPassphrase.isEmpty ? nil : importPassphrase
                                )
                                pastedPEM = ""
                                importLabel = ""
                                importPassphrase = ""
                                importError = nil
                                showPasteImport = false
                            } catch {
                                importError = error.localizedDescription
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                Section("Saved Keys (Device Keychain Only)") {
                    if store.sshKeys.isEmpty {
                        Text("No SSH keys stored yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.sshKeys) { key in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(key.label).font(.headline)
                                    Spacer()
                                    Text(key.keyType)
                                        .font(.caption2.monospaced())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                }
                                Text(key.fingerprint)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                if let pub = key.publicKey {
                                    Button {
                                        UIPasteboard.general.string = pub
                                        copiedKeyID = key.id
                                    } label: {
                                        Label(
                                            copiedKeyID == key.id ? "Public Key Copied!" : "Copy Public Key",
                                            systemImage: copiedKeyID == key.id ? "checkmark.circle.fill" : "doc.on.doc"
                                        )
                                        .font(.caption.weight(.medium))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.vertical, 4)
                            .swipeActions {
                                Button(role: .destructive) {
                                    store.deleteSSHKey(key)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("SSH Keys")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showFileImport, allowedContentTypes: [.item]) { result in
                if case .success(let url) = result {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    if let content = try? String(contentsOf: url, encoding: .utf8) {
                        do {
                            _ = try store.importPrivateKey(pem: content, label: url.lastPathComponent, passphrase: nil)
                        } catch {
                            importError = error.localizedDescription
                            showPasteImport = true
                        }
                    }
                }
            }
        }
    }
}

private struct SSHConfigImportSheet: View {
    @Bindable var store: RelayAppStore
    @Environment(\.dismiss) private var dismiss
    @State private var configText = ""
    @State private var importedCount: Int?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("Paste ~/.ssh/config snippets. RelayCore parses Host, HostName, User, Port, # @group and # @desc.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                TextEditor(text: $configText)
                    .font(.system(size: 13, design: .monospaced))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.25)))
                if let importedCount {
                    Text("Imported \(importedCount) servers.")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
            .padding()
            .navigationTitle("Import SSH Config")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(store.tr("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Import") {
                        let parsed = RelayHostReader.parse(configText)
                        for h in parsed {
                            let profile = IOSHostProfile(
                                name: h.name,
                                address: h.effectiveHost,
                                port: h.effectivePort,
                                user: h.user.isEmpty ? "root" : h.user,
                                group: h.group
                            )
                            store.saveHost(profile)
                        }
                        importedCount = parsed.count
                        if !parsed.isEmpty { dismiss() }
                    }
                    .fontWeight(.semibold)
                    .disabled(configText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
