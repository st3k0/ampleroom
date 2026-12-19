import SwiftUI

/// Drill-down view of folder sizes, starting at the home folder.
struct SpaceMapView: View {
    @State private var path: [URL] = [URL(fileURLWithPath: NSHomeDirectory())]
    @State private var entries: [Entry] = []
    @State private var loading = false
    @State private var loadTask: Task<Void, Never>?
    @State private var cache: [URL: [Entry]] = [:]

    struct Entry: Identifiable, Hashable {
        var id: URL { url }
        let url: URL
        var bytes: Int64?
        let isDirectory: Bool
    }

    private var current: URL { path.last! }
    private var maxBytes: Int64 { entries.compactMap(\.bytes).max() ?? 1 }
    private var totalBytes: Int64 { entries.compactMap(\.bytes).reduce(0, +) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(Array(path.enumerated()), id: \.offset) { i, url in
                    if i > 0 { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
                    Button(i == 0 ? "~" : url.lastPathComponent) {
                        path = Array(path.prefix(i + 1))
                    }
                    .buttonStyle(.borderless)
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Text(totalBytes.bytesString).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Button {
                    cache[current] = nil
                    load()
                } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help("Measure again")
            }
            .padding(12)
            Divider()
            List(entries) { e in
                row(e)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { if e.isDirectory { path.append(e.url) } }
                    .contextMenu {
                        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([e.url]) }
                        if e.isDirectory { Button("Open") { path.append(e.url) } }
                    }
            }
            .listStyle(.inset)
            Text("Double-click a folder to open it. Sizes are measured live and can take a moment for big folders.")
                .font(.caption).foregroundStyle(.tertiary).padding(8)
        }
        .navigationTitle("Space Map")
        .onAppear(perform: load)
        .onChange(of: path) { load() }
    }

    private func row(_ e: Entry) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: e.url.path))
                .resizable().frame(width: 20, height: 20)
            Text(e.url.lastPathComponent).lineLimit(1)
                .frame(width: 260, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary).frame(height: 8)
                    if let b = e.bytes {
                        Capsule().fill(Color.accentColor.gradient)
                            .frame(width: max(2, geo.size.width * Double(b) / Double(max(maxBytes, 1))), height: 8)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 20)
            Group {
                if let b = e.bytes { Text(b.bytesString) } else { ProgressView().controlSize(.mini) }
            }
            .font(.callout.monospacedDigit())
            .frame(width: 80, alignment: .trailing)
            if e.isDirectory {
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            } else {
                Image(systemName: "chevron.right").hidden()
            }
        }
        .padding(.vertical, 2)
    }

    private func load() {
        loadTask?.cancel()
        let dir = current
        if let cached = cache[dir] {
            entries = cached
            return
        }
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey], options: [])) ?? []
        entries = urls.compactMap { url in
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey])
            if v?.isSymbolicLink == true { return nil }
            let isDir = v?.isDirectory == true && url.pathExtension != "app"
            return Entry(url: url, bytes: isDir || url.pathExtension == "app" ? nil : Int64(v?.totalFileAllocatedSize ?? 0), isDirectory: isDir)
        }
        sortEntries()
        loading = true
        loadTask = Task {
            let pending = entries.filter { $0.bytes == nil }.map(\.url)
            await withTaskGroup(of: (URL, Int64).self) { group in
                var it = pending.makeIterator()
                for _ in 0..<6 { if let u = it.next() { group.addTask { (u, await Shell.diskUsage(u)) } } }
                for await (url, bytes) in group {
                    if Task.isCancelled { return }
                    if let i = entries.firstIndex(where: { $0.url == url }) { entries[i].bytes = bytes }
                    sortEntries()
                    if let u = it.next() { group.addTask { (u, await Shell.diskUsage(u)) } }
                }
            }
            if !Task.isCancelled {
                cache[dir] = entries
                loading = false
            }
        }
    }

    private func sortEntries() {
        entries.sort { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
    }
}
