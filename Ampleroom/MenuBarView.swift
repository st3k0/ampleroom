import SwiftUI

struct MenuBarView: View {
    @Environment(Store.self) private var store
    @Environment(Updater.self) private var updater
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let v = store.volume
        let tint: Color = store.isLowOnSpace ? .red : (v.fractionUsed > 0.85 ? .orange : .accentColor)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "internaldrive").foregroundStyle(.secondary)
                Text("Macintosh HD").font(.headline)
                Spacer()
                Text("\(Int(v.fractionUsed * 100))% used").font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value: v.fractionUsed).tint(tint)
            HStack(alignment: .firstTextBaseline) {
                Text(v.available.bytesString).font(.title2.weight(.semibold).monospacedDigit())
                Text("free of \(v.total.bytesString)").foregroundStyle(.secondary)
            }
            if store.isLowOnSpace {
                Label("Below your \(store.lowSpaceThresholdGB) GB warning limit", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.red)
            }

            Divider()

            if store.isScanning {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(store.toSize > 0 ? "Measuring \(store.sized)/\(store.toSize)…" : store.status)
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else if store.lastScan != nil {
                VStack(alignment: .leading, spacing: 4) {
                    row("Safe to clean", store.total(safety: .safe), .green)
                    row("Worth reviewing", store.total(safety: .review), .orange)
                }
                if let d = store.lastScan {
                    Text("Scanned \(d.relative)").font(.caption).foregroundStyle(.tertiary)
                }
            } else {
                Text("Not scanned yet.").font(.callout).foregroundStyle(.secondary)
            }

            if !store.hasFullDiskAccess {
                Button { store.openFullDiskAccessSettings() } label: {
                    Label("Grant Full Disk Access for complete results", systemImage: "lock.shield")
                        .font(.caption)
                }
                .buttonStyle(.link)
            }

            Divider()

            HStack {
                Button("Open Ampleroom") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.borderedProminent)
                Button(store.isScanning ? "Scanning…" : "Scan Now") { store.scan() }
                    .disabled(store.isScanning)
                Spacer()
                Menu {
                    Button("Settings…") {
                        openSettings()
                        NSApp.activate(ignoringOtherApps: true)
                    }
                    if updater.isEnabled {
                        CheckForUpdatesButton(updater: updater)
                    }
                    Divider()
                    Button("Quit Ampleroom") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .padding(16)
        .frame(width: 300)
        .onAppear { store.refreshVolume() }
    }

    private func row(_ title: String, _ bytes: Int64, _ color: Color) -> some View {
        HStack {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title)
            Spacer()
            Text(bytes.bytesString).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}

/// Shown at the top of the Overview when the app can't see protected folders.
struct FullDiskAccessBanner: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Give Ampleroom Full Disk Access for complete results").font(.headline)
                Text("Without it, macOS hides the Trash, iPhone backups and some app data, so they show up as smaller or missing. Turn Ampleroom on in System Settings › Privacy & Security › Full Disk Access, then scan again.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                Button("Open Settings…") { store.openFullDiskAccessSettings() }
                    .buttonStyle(.borderedProminent)
                Button("Reveal App") {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                .buttonStyle(.link)
                .font(.caption)
                .help("Drag the app into the Full Disk Access list if it isn't there")
            }
        }
        .padding(16)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.orange.opacity(0.3)))
    }
}
