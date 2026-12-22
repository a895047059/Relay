import RelayCore
import SwiftUI

/// Adaptive mobile root:
/// - iPhone (compact): Ergonomic 4-tab bottom TabView (`Sessions`, `Servers`, `Files`, `Settings`)
/// - iPad (regular): Native `NavigationSplitView` sidebar + spacious detail workspace
struct RootNavigationView: View {
    @Bindable var store: RelayAppStore
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if sizeClass == .regular {
                iPadSplitView
            } else {
                iPhoneTabView
            }
        }
        .fullScreenCover(
            isPresented: Binding(
                get: { store.activeSession != nil },
                set: { if !$0 { store.activeSessionID = nil } }
            )
        ) {
            if let session = store.activeSession {
                TerminalWorkspaceScreen(store: store, session: session) {
                    store.activeSessionID = nil
                }
            }
        }
        .sheet(
            item: Binding(
                get: { store.activeSession == nil ? store.pendingHostKeyChallenge : nil },
                set: { if $0 == nil && store.activeSession == nil && store.pendingHostKeyChallenge != nil {
                    store.resolveHostKeyChallenge(accept: false)
                } }
            )
        ) { challenge in
            HostKeyVerificationSheet(challenge: challenge) { accepted in
                store.resolveHostKeyChallenge(accept: accepted)
            }
            .interactiveDismissDisabled(true)
        }
        .alert(
            "Relay",
            isPresented: Binding(
                get: { store.globalErrorMessage != nil },
                set: { if !$0 { store.globalErrorMessage = nil } }
            )
        ) {
            Button(store.tr("OK"), role: .cancel) {}
        } message: {
            Text(store.globalErrorMessage ?? "")
        }
        .onChange(of: scenePhase) { _, newPhase in
            store.handleScenePhaseChange(newPhase)
        }
    }

    // MARK: - iPhone 4-Tab Bottom Navigation

    private var iPhoneTabView: some View {
        TabView(selection: $store.selectedTab) {
            SessionsTabView(store: store)
                .tabItem {
                    Label(store.tr("Remote Sessions"), systemImage: "terminal")
                }
                .tag(MainTab.sessions)
                .badge(store.sessions.filter(\.hasUnread).count)

            ServersTabView(store: store)
                .tabItem {
                    Label(store.tr("Servers"), systemImage: "server.rack")
                }
                .tag(MainTab.servers)

            FilesTabView(store: store)
                .tabItem {
                    Label(store.tr("Remote Files"), systemImage: "folder")
                }
                .tag(MainTab.files)

            SettingsTabView(store: store)
                .tabItem {
                    Label(store.tr("Settings"), systemImage: "gearshape")
                }
                .tag(MainTab.settings)
        }
    }

    // MARK: - iPad Adaptive NavigationSplitView

    private var iPadSplitView: some View {
        NavigationSplitView {
            List(selection: Binding<MainTab?>(
                get: { store.selectedTab },
                set: { if let val = $0 { store.selectedTab = val } }
            )) {
                Section("Workspace") {
                    Label(store.tr("Remote Sessions"), systemImage: "terminal").tag(MainTab.sessions)
                    Label(store.tr("Servers"), systemImage: "server.rack").tag(MainTab.servers)
                    Label(store.tr("Remote Files"), systemImage: "folder").tag(MainTab.files)
                    Label(store.tr("Settings"), systemImage: "gearshape").tag(MainTab.settings)
                }

                if !store.sessions.isEmpty {
                    Section("Open Terminals") {
                        ForEach(store.sessions) { item in
                            Button {
                                item.markViewed()
                                store.activeSessionID = item.id
                            } label: {
                                HStack {
                                    Circle().fill(item.state.badgeColor).frame(width: 8, height: 8)
                                    Text(item.session.displayName)
                                        .lineLimit(1)
                                    Spacer()
                                    if item.hasUnread {
                                        Circle().fill(Color.yellow).frame(width: 7, height: 7)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Relay")
        } detail: {
            switch store.selectedTab {
            case .sessions: SessionsTabView(store: store)
            case .servers: ServersTabView(store: store)
            case .files: FilesTabView(store: store)
            case .settings: SettingsTabView(store: store)
            }
        }
    }
}

/// TOFU Host Key Verification Modal (distinguishes first-time trust vs critical key-change mismatch).
struct HostKeyVerificationSheet: View {
    let challenge: HostKeyChallenge
    let onDecision: (Bool) -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: challenge.isMismatch ? "exclamationmark.shield.fill" : "lock.shield.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(challenge.isMismatch ? .red : .accentColor)
                    .padding(.top, 16)

                Text(challenge.isMismatch ? "HOST KEY CHANGED!" : "Verify Host Fingerprint")
                    .font(.title2.bold())
                    .foregroundStyle(challenge.isMismatch ? .red : .primary)

                Text(
                    challenge.isMismatch
                        ? "The SSH host key for \(challenge.host):\(challenge.port) does NOT match the previously trusted fingerprint. This could indicate a man-in-the-middle attack or a reinstalled server."
                        : "First connection to \(challenge.host):\(challenge.port). Verify this \(challenge.keyType) fingerprint matches your server before trusting."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

                VStack(alignment: .leading, spacing: 10) {
                    if let expected = challenge.expectedFingerprint {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Previously Trusted")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                            Text(expected)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                        Divider()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(challenge.isMismatch ? "Received (Untrusted)" : "Server Fingerprint (\(challenge.keyType))")
                            .font(.caption.bold())
                            .foregroundStyle(challenge.isMismatch ? .red : .secondary)
                        Text(challenge.fingerprint)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal)

                Spacer()

                VStack(spacing: 10) {
                    Button(role: challenge.isMismatch ? .destructive : nil) {
                        onDecision(true)
                    } label: {
                        Text(challenge.isMismatch ? "Replace Trusted Key & Connect" : "Trust & Connect")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(challenge.isMismatch ? .red : .accentColor)

                    Button(role: .cancel) {
                        onDecision(false)
                    } label: {
                        Text("Reject Connection")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal)
                .padding(.bottom, 16)
            }
            .navigationTitle("SSH Host Verification")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}
