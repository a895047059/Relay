import RelayCore
import SwiftUI

struct SettingsTabView: View {
    @Bindable var store: RelayAppStore
    @State private var showPrivacySheet = false

    private var lightThemes: [RelayThemeSpec] {
        RelayThemeSpec.presets.filter { !$0.dark }
    }

    private var darkThemes: [RelayThemeSpec] {
        RelayThemeSpec.presets.filter { $0.dark }
    }

    var body: some View {
        NavigationStack {
            List {
                // Live Terminal Theme Preview
                Section(store.tr("Theme")) {
                    liveThemePreviewCard(store.currentTheme)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Light (\(lightThemes.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        themeGrid(lightThemes)

                        Text("Dark (\(darkThemes.count))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                        themeGrid(darkThemes)
                    }
                    .padding(.vertical, 6)
                }

                // Typography
                Section("Typography & Readability") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Font Size")
                            Spacer()
                            Text("\(Int(store.fontSize)) pt")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $store.fontSize, in: 9...24, step: 1)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Line Height")
                            Spacer()
                            Text(String(format: "%.2fx", store.lineHeightMultiplier))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $store.lineHeightMultiplier, in: 1.0...1.5, step: 0.05)
                    }

                    Toggle("Improve Contrast (4.5:1)", isOn: $store.improveContrast)
                }

                // Terminal Keyboard Accessory Bar
                Section("Terminal Keyboard") {
                    NavigationLink {
                        AccessoryBarSettingsView(store: store)
                    } label: {
                        LabeledContent("Accessory Bar Keys", value: "\(store.accessoryPreferences.enabledKeys.count) active")
                    }
                }

                // 10 Languages
                Section(store.tr("Language")) {
                    Picker(store.tr("Language"), selection: $store.language) {
                        ForEach(RelayLanguageCode.allCases, id: \.self) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .accessibilityIdentifier("relay.languagePicker")
                }

                // Security & Known Hosts
                Section("Security") {
                    Toggle(isOn: $store.defaultRequireBiometrics) {
                        Label("Default Face ID / Touch ID Lock", systemImage: "faceid")
                    }

                    NavigationLink {
                        KnownHostsManagerView(knownHosts: store.knownHosts)
                    } label: {
                        LabeledContent("Trusted Host Fingerprints", value: "\(store.knownHosts.entries.count)")
                    }
                }

                // Demo Mode
                Section("Evaluation Sandbox") {
                    if store.isDemoWorkspaceActive {
                        Button(role: .destructive) {
                            store.exitDemoWorkspace()
                        } label: {
                            Label("Exit Demo Workspace", systemImage: "xmark.circle")
                        }
                    } else {
                        Button {
                            store.enterDemoWorkspace()
                        } label: {
                            Label("Try Demo Workspace", systemImage: "sparkles")
                        }
                    }
                }

                // About & Privacy
                Section("About Relay") {
                    LabeledContent("Version", value: "1.8.7 (30)")
                    Button {
                        showPrivacySheet = true
                    } label: {
                        Label("Privacy Policy", systemImage: "hand.raised.fill")
                    }
                    Link(destination: URL(string: "https://github.com/a895047059/Relay/issues")!) {
                        Label("Support & Feedback", systemImage: "questionmark.circle")
                    }
                }
            }
            .navigationTitle(store.tr("Settings"))
            .sheet(isPresented: $showPrivacySheet) {
                PrivacyPolicySheet()
            }
        }
    }

    private func liveThemePreviewCard(_ theme: RelayThemeSpec) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(theme.localizedName(language: store.language))
                    .font(.caption.bold())
                    .foregroundStyle(theme.fgColor)
                Spacer()
                HStack(spacing: 4) {
                    ForEach(Array(theme.palette.prefix(6).enumerated()), id: \.offset) { _, hex in
                        Circle()
                            .fill(Color(uiColor: RelayThemeSpec.uiColor(hex: hex)))
                            .frame(width: 8, height: 8)
                    }
                }
            }
            Text("$ zmx attach api-deploy")
                .font(.system(size: min(store.fontSize, 15), design: .monospaced))
                .foregroundStyle(Color(uiColor: RelayThemeSpec.uiColor(hex: theme.palette.indices.contains(2) ? theme.palette[2] : theme.foreground)))
            Text("[OK] Connected · 12 themes · 10 languages")
                .font(.system(size: min(store.fontSize, 14), design: .monospaced))
                .foregroundStyle(theme.fgColor.opacity(0.88))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.bgColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
    }

    private func themeGrid(_ themes: [RelayThemeSpec]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: 10)], spacing: 10) {
            ForEach(themes) { theme in
                let selected = store.currentTheme.id == theme.id
                Button {
                    store.selectedThemeID = theme.id
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            Circle().fill(Color(uiColor: RelayThemeSpec.uiColor(hex: theme.palette[1]))).frame(width: 7, height: 7)
                            Circle().fill(Color(uiColor: RelayThemeSpec.uiColor(hex: theme.palette[2]))).frame(width: 7, height: 7)
                            Circle().fill(Color(uiColor: RelayThemeSpec.uiColor(hex: theme.palette[4]))).frame(width: 7, height: 7)
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        Text("Aa >_")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(theme.fgColor)
                        Text(theme.localizedName(language: store.language))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(theme.fgColor.opacity(0.8))
                            .lineLimit(1)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.bgColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected ? 2 : 0.8)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct AccessoryBarSettingsView: View {
    @Bindable var store: RelayAppStore

    var body: some View {
        List {
            Section("Enabled Keys (Drag to Reorder)") {
                ForEach(store.accessoryPreferences.enabledKeys) { key in
                    HStack {
                        Text(key.label)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 58, alignment: .leading)
                        Text(key.accessibilityName)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .onMove { from, to in
                    store.accessoryPreferences.enabledKeys.move(fromOffsets: from, toOffset: to)
                }
                .onDelete { offsets in
                    if store.accessoryPreferences.enabledKeys.count > 1 {
                        store.accessoryPreferences.enabledKeys.remove(atOffsets: offsets)
                    }
                }
            }

            let disabled = TerminalAccessoryKey.allCases.filter { !store.accessoryPreferences.enabledKeys.contains($0) }
            if !disabled.isEmpty {
                Section("Hidden Keys") {
                    ForEach(disabled) { key in
                        Button {
                            store.accessoryPreferences.enabledKeys.append(key)
                        } label: {
                            Label("\(key.label) — \(key.accessibilityName)", systemImage: "plus.circle")
                        }
                    }
                }
            }

            Section {
                Button("Reset to Default Layout") {
                    store.accessoryPreferences = .default
                }
            }
        }
        .navigationTitle("Accessory Bar")
        .toolbar {
            EditButton()
        }
    }
}

private struct KnownHostsManagerView: View {
    @Bindable var knownHosts: KnownHostStore

    var body: some View {
        List {
            if knownHosts.entries.isEmpty {
                ContentUnavailableView(
                    "No Trusted Hosts",
                    systemImage: "checkmark.shield",
                    description: Text("Host key fingerprints you approve on first connection (TOFU) will appear here.")
                )
            } else {
                ForEach(knownHosts.entries) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(entry.id).font(.headline.monospaced())
                            Spacer()
                            Text(entry.keyType).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                        Text(entry.fingerprint)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            knownHosts.remove(id: entry.id)
                        } label: {
                            Label("Revoke", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle("Trusted Fingerprints")
        .toolbar {
            if !knownHosts.entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear All", role: .destructive) {
                        knownHosts.removeAll()
                    }
                }
            }
        }
    }
}

private struct PrivacyPolicySheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Zero Data Collection")
                        .font(.headline)
                    Text("Relay does not collect, track, or transmit any personal data, analytics, server addresses, terminal output, or files to any developer or third-party server.")
                        .foregroundStyle(.secondary)

                    Text("Local Keychain Only")
                        .font(.headline)
                    Text("SSH passwords and private keys are stored exclusively in the iOS Keychain using AfterFirstUnlockThisDeviceOnly protection, with optional Face ID / Touch ID authentication.")
                        .foregroundStyle(.secondary)

                    Text("Direct Connections & Sandboxed Previews")
                        .font(.headline)
                    Text("Relay connects only to SSH servers you explicitly configure. HTML and SVG file previews execute inside a non-persistent WebKit sandbox with scripts and external network requests completely blocked.")
                        .foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("Privacy Policy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
