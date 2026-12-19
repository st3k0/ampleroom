import SwiftUI

struct CategoryView: View {
    @Environment(Store.self) private var store
    let category: Category
    @State private var selected = Set<UUID>()
    @State private var request: CleanRequest?
    @State private var filter: Safety?

    private var items: [Finding] {
        store.findings(in: category).filter { filter == nil || $0.safety == filter }
    }

    private var selectedItems: [Finding] {
        store.findings.filter { selected.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            List {
                ForEach(items) { f in
                    FindingRow(finding: f, selected: Binding(
                        get: { selected.contains(f.id) },
                        set: { if $0 { selected.insert(f.id) } else { selected.remove(f.id) } }
                    ))
                    .contextMenu { menu(f) }
                }
            }
            .listStyle(.inset)
            Divider()
            footer
        }
        .navigationTitle(category.rawValue)
        .onChange(of: category) { selected = []; filter = nil }
        .sheet(item: $request) { CleanSheet(items: $0.items) }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: category.icon)
                .font(.title2)
                .foregroundStyle(category.color)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(category.summary).font(.callout).foregroundStyle(.secondary)
                Text("\(items.count) items · \(items.reduce(Int64(0)) { $0 + $1.bytes }.bytesString)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Picker("Show", selection: $filter) {
                Text("All").tag(Safety?.none)
                ForEach(Safety.allCases, id: \.self) { Text($0.label).tag(Safety?.some($0)) }
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
        .padding(16)
    }

    private var footer: some View {
        let cleanable = items.filter { $0.action.isCleanable }
        let bytes = selectedItems.reduce(Int64(0)) { $0 + $1.bytes }
        return HStack {
            Button("Select Safe") {
                selected = Set(cleanable.filter { $0.safety == .safe }.map(\.id))
            }
            .disabled(!cleanable.contains { $0.safety == .safe })
            Button("Select All") { selected = Set(cleanable.map(\.id)) }
                .disabled(cleanable.isEmpty)
            Button("Deselect") { selected = [] }
                .disabled(selected.isEmpty)
            Spacer()
            Button {
                request = CleanRequest(items: selectedItems)
            } label: {
                Label(selected.isEmpty ? "Clean" : "Clean \(selected.count) (\(bytes.bytesString))", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .disabled(selected.isEmpty || store.isCleaning)
        }
        .padding(12)
    }

    @ViewBuilder
    private func menu(_ f: Finding) -> some View {
        Button("Reveal in Finder") { store.reveal(f) }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(f.url?.path ?? "", forType: .string)
        }
        Divider()
        Button("Ignore — Never Suggest Again") {
            selected.remove(f.id)
            store.ignore(f)
        }
        if f.action.isCleanable {
            Divider()
            Button("Clean…") { request = CleanRequest(items: [f]) }
        }
    }
}

struct FindingRow: View {
    @Environment(Store.self) private var store
    let finding: Finding
    var selected: Binding<Bool>?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if let selected {
                Toggle("", isOn: selected)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .disabled(!finding.action.isCleanable)
                    .padding(.top, 2)
            }
            Image(systemName: finding.category.icon)
                .foregroundStyle(finding.category.color)
                .frame(width: 18)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let p = finding.project {
                        Text(p).fontWeight(.semibold)
                        Text("›").foregroundStyle(.tertiary)
                    }
                    Text(finding.title).lineLimit(1)
                    SafetyBadge(safety: finding.safety)
                }
                Text(finding.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text(finding.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let cmd = finding.action.commandDescription {
                    Text("Runs: \(cmd)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 4) {
                Text(finding.bytes.bytesString)
                    .font(.body.weight(.semibold).monospacedDigit())
                if let d = finding.lastActive {
                    Text(d.relative).font(.caption).foregroundStyle(.tertiary)
                }
                Button { store.reveal(finding) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless)
                    .help("Reveal in Finder")
            }
        }
        .padding(.vertical, 6)
    }
}

struct CleanSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let items: [Finding]
    @State private var started = false

    private var cleanable: [Finding] { items.filter { $0.action.isCleanable } }
    private var risky: [Finding] { cleanable.filter { $0.safety != .safe } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !started {
                Text("Clean \(cleanable.count) item(s)?").font(.title2.weight(.semibold))
                Text("This frees about \(cleanable.reduce(Int64(0)) { $0 + $1.bytes }.bytesString).")
                    .foregroundStyle(.secondary)
                if !risky.isEmpty {
                    Label("\(risky.count) item(s) are marked Review or Personal. Make sure you don't need them.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                List(cleanable) { f in
                    HStack {
                        SafetyBadge(safety: f.safety)
                        VStack(alignment: .leading) {
                            Text([f.project, f.title].compactMap { $0 }.joined(separator: " › ")).lineLimit(1)
                            Text(f.action.commandDescription ?? f.path)
                                .font(.caption.monospaced()).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Text(f.bytes.bytesString).monospacedDigit()
                    }
                }
                .frame(minHeight: 180)
                Text("“Delete” frees the space right away. “Move to Trash” lets you undo, but only applies to files and frees space after you empty the Trash.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Move to Trash") { run(toTrash: true) }
                        .disabled(!cleanable.allSatisfy { $0.action.isFileDeletion })
                    Button("Delete", role: .destructive) { run(toTrash: false) }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .keyboardShortcut(.defaultAction)
                }
            } else {
                HStack {
                    Text(store.isCleaning ? "Cleaning…" : "Finished").font(.title2.weight(.semibold))
                    if store.isCleaning { ProgressView().controlSize(.small) }
                }
                if store.isCleaning { Text(store.status).foregroundStyle(.secondary) }
                List(store.cleanLog, id: \.self) { line in
                    Text(line)
                        .font(.callout)
                        .foregroundStyle(line.hasPrefix("✗") ? .red : .primary)
                }
                .frame(minHeight: 200)
                HStack {
                    Spacer()
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(store.isCleaning)
                }
            }
        }
        .padding(20)
        .frame(width: 620, height: 480)
    }

    private func run(toTrash: Bool) {
        started = true
        Task { await store.clean(cleanable, toTrash: toTrash) }
    }
}
