import SwiftUI

struct AppsView: View {
    @Environment(Store.self) private var store
    @State private var search = ""
    @State private var sort: Sort = .size
    @State private var selection: InstalledApp.ID?

    enum Sort: String, CaseIterable { case size = "Size", lastUsed = "Last used", name = "Name" }

    private var visible: [InstalledApp] {
        let filtered = store.apps.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        switch sort {
        case .size: return filtered.sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
        case .lastUsed: return filtered.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        case .name: return filtered
        }
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack {
                    TextField("Search apps", text: $search).textFieldStyle(.roundedBorder)
                    Picker("Sort", selection: $sort) {
                        ForEach(Sort.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .padding(10)
                Divider()
                List(visible, selection: $selection) { app in
                    AppRow(app: app).tag(app.id)
                }
                .listStyle(.inset)
                Divider()
                HStack {
                    if store.appsLoading { ProgressView().controlSize(.small) }
                    Text("\(store.apps.count) apps · \(store.apps.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) }.bytesString)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    Button { store.loadApps() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless)
                        .disabled(store.appsLoading)
                        .help("Reload apps")
                }
                .padding(8)
            }
            .frame(minWidth: 300, idealWidth: 360, maxWidth: 460)

            Group {
                if let id = selection, let app = store.apps.first(where: { $0.id == id }) {
                    AppDetail(app: app).id(app.id)
                } else {
                    ContentUnavailableView("Select an app", systemImage: "app.dashed",
                                           description: Text("See how much space it uses, what it leaves behind, and uninstall it cleanly."))
                }
            }
            .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Applications")
        .onAppear { if store.apps.isEmpty { store.loadApps() } }
    }
}

struct AppRow: View {
    let app: InstalledApp

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).lineLimit(1)
                Text(lastUsedText(app.lastUsed))
                    .font(.caption)
                    .foregroundStyle(isStale(app.lastUsed) ? .orange : .secondary)
            }
            Spacer()
            if let b = app.bytes {
                Text(b.bytesString).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.mini)
            }
        }
        .padding(.vertical, 2)
    }
}

func lastUsedText(_ date: Date?) -> String {
    guard let date else { return "Never opened (or unknown)" }
    return "Last opened \(date.relative)"
}

func isStale(_ date: Date?) -> Bool {
    guard let date else { return true }
    return date.daysAgo > 90
}

struct AppDetail: View {
    @Environment(Store.self) private var store
    let app: InstalledApp
    @State private var leftovers: [Leftover] = []
    @State private var chosen = Set<String>()
    @State private var loading = true
    @State private var confirming = false
    @State private var working = false
    @State private var result: String?

    private var chosenLeftovers: [Leftover] { leftovers.filter { chosen.contains($0.id) } }
    private var total: Int64 { (app.bytes ?? 0) + chosenLeftovers.reduce(0) { $0 + $1.bytes } }
    private var isRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).contains { !$0.isTerminated }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if app.isApple {
                    note("This app comes from Apple. You can remove it, and download it again from the App Store later.", "apple.logo", .secondary)
                }
                if isRunning {
                    note("\(app.name) is running. Quit it before uninstalling.", "exclamationmark.triangle.fill", .orange)
                }
                leftoverList
                if let result {
                    note(result, result.hasPrefix("Moved") ? "checkmark.circle.fill" : "xmark.octagon.fill",
                         result.hasPrefix("Moved") ? .green : .red)
                }
            }
            .padding(20)
        }
        .safeAreaInset(edge: .bottom) { footer }
        .task { await load() }
        .confirmationDialog("Uninstall \(app.name)?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Move to Trash (\(total.bytesString))", role: .destructive) { Task { await uninstall() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The app" + (chosenLeftovers.isEmpty ? "" : " and \(chosenLeftovers.count) leftover item(s)") + " will be moved to the Trash. You can put them back from the Trash until you empty it.")
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable().frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.title2.weight(.semibold))
                Text([app.version.isEmpty ? nil : "Version \(app.version)", app.bundleID.isEmpty ? nil : app.bundleID,
                      app.isAppStore ? "App Store" : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Text(lastUsedText(app.lastUsed)).font(.callout)
                    .foregroundStyle(isStale(app.lastUsed) ? .orange : .secondary)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
                    .buttonStyle(.link).font(.caption)
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text((app.bytes ?? 0).bytesString).font(.title3.weight(.semibold).monospacedDigit())
                Text("app size").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var leftoverList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Files it keeps in your Library").font(.headline)
                if loading { ProgressView().controlSize(.small) }
            }
            if !loading && leftovers.isEmpty {
                Text("No related files found.").foregroundStyle(.secondary)
            }
            ForEach(leftovers) { l in
                HStack(alignment: .top) {
                    Toggle("", isOn: Binding(
                        get: { chosen.contains(l.id) },
                        set: { if $0 { chosen.insert(l.id) } else { chosen.remove(l.id) } }
                    ))
                    .toggleStyle(.checkbox).labelsHidden()
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(l.kind)
                            if l.isUserData {
                                Text("Your data").font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Color.orange.opacity(0.15), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                        }
                        Text(l.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Text(l.bytes.bytesString).monospacedDigit().foregroundStyle(.secondary)
                    Button { NSWorkspace.shared.activateFileViewerSelecting([l.url]) } label: { Image(systemName: "magnifyingglass") }
                        .buttonStyle(.borderless)
                }
                .padding(.vertical, 3)
            }
            if leftovers.contains(where: \.isUserData) {
                Text("Items marked “Your data” can hold settings, documents or chat history. They are not selected unless you tick them.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var footer: some View {
        HStack {
            Text("Frees \(total.bytesString)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Spacer()
            if working { ProgressView().controlSize(.small) }
            Button(role: .destructive) { confirming = true } label: {
                Label("Uninstall…", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(working || loading || isRunning)
        }
        .padding(12)
        .background(.bar)
    }

    private func note(_ text: String, _ icon: String, _ color: Color) -> some View {
        Label(text, systemImage: icon)
            .foregroundStyle(color)
            .font(.callout)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func load() async {
        loading = true
        leftovers = await AppsScanner.leftovers(for: app)
        chosen = Set(leftovers.filter { !$0.isUserData }.map(\.id))
        loading = false
    }

    private func uninstall() async {
        working = true
        if let error = await store.uninstall(app, leftovers: chosenLeftovers) {
            result = "Could not uninstall: \(error)"
        } else {
            result = "Moved \(app.name) to the Trash."
        }
        working = false
    }
}
