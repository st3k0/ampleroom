import SwiftUI

@main
struct AmpleroomApp: App {
    @State private var store = Store()
    @State private var updater = Updater()

    var body: some Scene {
        Window("Ampleroom", id: "main") {
            ContentView()
                .environment(store)
                .frame(minWidth: 960, minHeight: 620)
                .onAppear { if store.hasOnboarded && store.lastScan == nil && !store.isScanning { store.scan() } }
                .sheet(isPresented: Binding(get: { !store.hasOnboarded }, set: { _ in })) {
                    OnboardingView()
                        .environment(store)
                        .interactiveDismissDisabled()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    store.refreshVolume()
                }
        }
        .defaultSize(width: 1180, height: 820)
        .windowToolbarStyle(.unified)
        .commands {
            if updater.isEnabled {
                CommandGroup(after: .appInfo) {
                    CheckForUpdatesButton(updater: updater)
                }
            }
            CommandGroup(after: .newItem) {
                Button("Scan Again") { store.scan() }
                    .keyboardShortcut("r")
                    .disabled(store.isScanning)
            }
        }

        MenuBarExtra(isInserted: Binding(get: { store.showInMenuBar }, set: { store.showInMenuBar = $0 })) {
            MenuBarView()
                .environment(store)
                .environment(updater)
        } label: {
            Image(systemName: store.isLowOnSpace ? "exclamationmark.triangle.fill" : "internaldrive")
            Text(store.volume.available.shortBytes)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(store)
                .environment(updater)
        }
    }
}

enum SidebarItem: Hashable {
    case overview
    case spaceMap
    case apps
    case history
    case category(Category)
}

struct ContentView: View {
    @Environment(Store.self) private var store
    @State private var selection: SidebarItem? = .overview

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("Overview", systemImage: "gauge.with.dots.needle.67percent").tag(SidebarItem.overview)
                Label("Space Map", systemImage: "square.grid.3x3.square").tag(SidebarItem.spaceMap)
                Label("Applications", systemImage: "app.badge.checkmark").tag(SidebarItem.apps)
                Label("History", systemImage: "clock.arrow.circlepath").tag(SidebarItem.history)
                Section("Findings") {
                    ForEach(store.activeCategories) { c in
                        HStack {
                            Label(c.rawValue, systemImage: c.icon)
                            Spacer()
                            Text(sidebarSize(c))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .tag(SidebarItem.category(c))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 240)
        } detail: {
            switch selection {
            case .spaceMap: SpaceMapView()
            case .apps: AppsView()
            case .history: HistoryView()
            case .category(let c): CategoryView(category: c)
            default: OverviewView(selection: $selection)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if store.isScanning {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(store.toSize > 0 ? "\(store.sized)/\(store.toSize)" : store.status)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button { store.scan() } label: { Label("Scan", systemImage: "arrow.clockwise") }
                        .help("Scan again (⌘R)")
                }
            }
        }
    }

    private func sidebarSize(_ c: Category) -> String {
        let all = store.findings(in: c).reduce(Int64(0)) { $0 + $1.bytes }
        return all.bytesString
    }
}

struct SafetyBadge: View {
    let safety: Safety
    var body: some View {
        Text(safety.label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(safety.color.opacity(0.16), in: Capsule())
            .foregroundStyle(safety.color)
            .help(safety.explanation)
    }
}

struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(Updater.self) private var updater

    var body: some View {
        @Bindable var store = store
        TabView {
            Form {
                Section {
                    Picker("Show suggestions for", selection: $store.userMode) {
                        Text("Everyday use").tag(UserMode.everyday)
                        Text("Developers").tag(UserMode.developer)
                    }
                } header: {
                    Text("Mode")
                } footer: {
                    Text(store.userMode == .developer
                         ? "Includes build folders, dependencies, Xcode, Android, Docker and git worktrees."
                         : "Apps, downloads, caches, logs, Mail attachments and the Trash. Developer folders are not scanned.")
                        .foregroundStyle(.secondary)
                }
                Section("Menu bar") {
                    Toggle("Show free space in the menu bar", isOn: $store.showInMenuBar)
                    Toggle("Launch Ampleroom at login", isOn: Binding(get: { store.launchAtLogin }, set: { store.setLaunchAtLogin($0) }))
                    if let e = store.launchAtLoginError {
                        Text(e).font(.caption).foregroundStyle(.red)
                    }
                }
                Section {
                    Toggle("Notify me when free space is low", isOn: $store.notifyLowSpace)
                    Stepper(value: $store.lowSpaceThresholdGB, in: 5...200, step: 5) {
                        HStack {
                            Text("Warn below")
                            Spacer()
                            Text("\(store.lowSpaceThresholdGB) GB").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    .disabled(!store.notifyLowSpace)
                } header: {
                    Text("Low space warning")
                } footer: {
                    Text("Free space is checked every minute. You get one notification each time it drops below the limit.")
                        .foregroundStyle(.secondary)
                }
                if updater.isEnabled {
                    Section {
                        Toggle("Check for updates automatically", isOn: Binding(get: { updater.automaticallyChecks }, set: { updater.automaticallyChecks = $0 }))
                        HStack {
                            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                                .foregroundStyle(.secondary)
                            Spacer()
                            CheckForUpdatesButton(updater: updater)
                        }
                    } header: {
                        Text("Updates")
                    }
                }
                Section("Permissions") {
                    HStack {
                        Image(systemName: store.hasFullDiskAccess ? "checkmark.shield.fill" : "exclamationmark.shield")
                            .foregroundStyle(store.hasFullDiskAccess ? .green : .orange)
                        Text(store.hasFullDiskAccess ? "Full Disk Access granted" : "Full Disk Access not granted")
                        Spacer()
                        if !store.hasFullDiskAccess {
                            Button("Open Settings…") { store.openFullDiskAccessSettings() }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            if store.userMode == .developer {
            Form {
                Section {
                    List {
                        ForEach(store.projectRoots, id: \.self) { url in
                            HStack {
                                Image(systemName: "folder")
                                Text(url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                Spacer()
                                Button(role: .destructive) {
                                    store.projectRoots.removeAll { $0 == url }
                                } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                    .frame(minHeight: 140)
                    Button("Add Folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.allowsMultipleSelection = true
                        if panel.runModal() == .OK {
                            for url in panel.urls where !store.projectRoots.contains(url) { store.projectRoots.append(url) }
                        }
                    }
                } header: {
                    Text("Project folders")
                } footer: {
                    Text("Ampleroom looks inside these folders for build outputs, dependencies and git worktrees.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Projects", systemImage: "folder") }
            }

            Form {
                Section {
                    if store.ignored.isEmpty {
                        Text("Nothing ignored. Right-click any item and choose “Ignore” to hide it from future scans.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.ignored.sorted(), id: \.self) { path in
                        HStack {
                            Text(path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button("Stop Ignoring") { store.unignore(path) }
                                .buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text("Ignored items")
                } footer: {
                    Text("Ignored items never show up in scans. Changes apply from the next scan.").foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Ignored", systemImage: "eye.slash") }
        }
        .frame(width: 500, height: 540)
    }
}
