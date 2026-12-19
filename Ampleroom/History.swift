import SwiftUI

struct HistoryEntry: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var date: Date
    var title: String
    var path: String
    var bytes: Int64
    var method: String      // "Deleted", "Moved to Trash", "Command", "Uninstalled"
    var success: Bool
    var message: String?
}

/// Append-only log of everything Ampleroom cleaned, as JSON lines.
enum HistoryLog {
    static let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/Ampleroom/history.jsonl")

    static func append(_ entries: [HistoryEntry]) {
        guard !entries.isEmpty else { return }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        var data = Data()
        for e in entries {
            if let line = try? enc.encode(e) { data.append(line); data.append(0x0A) }
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(data)
            try? h.close()
        } else {
            try? data.write(to: url)
        }
    }

    static func load() -> [HistoryEntry] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return text.split(separator: "\n").compactMap { try? dec.decode(HistoryEntry.self, from: Data($0.utf8)) }.reversed()
    }
}

struct HistoryView: View {
    @Environment(Store.self) private var store

    private var freedTotal: Int64 {
        store.history.filter(\.success).reduce(0) { $0 + $1.bytes }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Everything Ampleroom removed, newest first.").foregroundStyle(.secondary)
                    Text("\(store.history.filter(\.success).count) items · \(freedTotal.bytesString) freed in total")
                        .font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                }
                Spacer()
                Button("Show Log File") {
                    NSWorkspace.shared.activateFileViewerSelecting([HistoryLog.url])
                }
                .disabled(!FileManager.default.fileExists(atPath: HistoryLog.url.path))
            }
            .padding(16)
            Divider()
            if store.history.isEmpty {
                ContentUnavailableView("Nothing cleaned yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Items you clean or uninstall will be listed here."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(store.history) {
                    TableColumn("Date") { e in
                        Text(e.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                    }
                    .width(min: 120, ideal: 140)
                    TableColumn("Item") { e in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.title).lineLimit(1)
                            Text(e.path).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    TableColumn("How") { e in Text(e.method).foregroundStyle(.secondary) }
                        .width(min: 90, ideal: 110)
                    TableColumn("Size") { e in Text(e.bytes.bytesString).monospacedDigit() }
                        .width(min: 70, ideal: 80)
                    TableColumn("Result") { e in
                        if e.success {
                            Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Label(e.message ?? "Failed", systemImage: "xmark.circle.fill").foregroundStyle(.red).lineLimit(1)
                                .help(e.message ?? "")
                        }
                    }
                    .width(min: 80, ideal: 160)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .navigationTitle("History")
    }
}
