import SwiftUI
import Charts

struct OverviewView: View {
    @Environment(Store.self) private var store
    @Binding var selection: SidebarItem?
    @State private var pendingClean: [Finding]?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !store.hasFullDiskAccess { FullDiskAccessBanner() }
                diskCard
                HStack(alignment: .top, spacing: 16) {
                    stat("Safe to clean", store.total(safety: .safe), .green, "Rebuilt or re-downloaded automatically")
                    stat("Worth reviewing", store.total(safety: .review), .orange, "Probably removable, check first")
                    stat("Personal / large data", store.total(safety: .personal), .red, "Your data, only if you're sure")
                }
                if !store.findings.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 16) {
                            breakdown.frame(minWidth: 400)
                            suggestions.frame(minWidth: 340)
                        }
                        VStack(spacing: 16) {
                            breakdown
                            suggestions
                        }
                    }
                    top
                } else if store.isScanning {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(store.status.isEmpty ? "Scanning…" : store.status).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding(24)
        }
        .navigationTitle("Overview")
        .sheet(item: Binding(get: { pendingClean.map(CleanRequest.init) }, set: { pendingClean = $0?.items })) { req in
            CleanSheet(items: req.items)
        }
    }

    private var diskCard: some View {
        let v = store.volume
        let tint: Color = v.fractionUsed > 0.9 ? .red : (v.fractionUsed > 0.75 ? .orange : .accentColor)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Macintosh HD").font(.headline)
                Spacer()
                Text("\(v.available.bytesString) free of \(v.total.bytesString)")
                    .font(.title3.weight(.semibold).monospacedDigit())
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(tint.gradient)
                        .frame(width: geo.size.width * v.fractionUsed)
                    let cleanable = Double(store.total(safety: .safe)) / Double(max(v.total, 1))
                    Capsule().fill(Color.green.opacity(0.55))
                        .frame(width: geo.size.width * min(cleanable, v.fractionUsed))
                        .offset(x: geo.size.width * max(v.fractionUsed - cleanable, 0))
                }
            }
            .frame(height: 14)
            HStack(spacing: 16) {
                legend(tint, "Used \(v.used.bytesString) (\(Int(v.fractionUsed * 100))%)")
                legend(.green.opacity(0.55), "Safe to clean \(store.total(safety: .safe).bytesString)")
                if v.importantAvailable > v.available {
                    legend(.secondary.opacity(0.3), "+\((v.importantAvailable - v.available).bytesString) purgeable by macOS")
                }
                Spacer()
                if let d = store.lastScan { Text("Scanned \(d.relative)").foregroundStyle(.secondary) }
            }
            .font(.caption)
        }
        .padding(18)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text)
        }
    }

    private func stat(_ title: String, _ bytes: Int64, _ color: Color, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(bytes.bytesString).font(.system(size: 28, weight: .semibold).monospacedDigit()).foregroundStyle(color)
            Text(caption).font(.caption).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var breakdown: some View {
        let data = store.activeCategories.map { ($0, store.findings(in: $0).reduce(Int64(0)) { $0 + $1.bytes }) }
            .sorted { $0.1 > $1.1 }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Where the space goes").font(.headline)
            HStack(alignment: .center, spacing: 16) {
                Chart(data, id: \.0) { item in
                    SectorMark(angle: .value("Size", item.1), innerRadius: .ratio(0.6), angularInset: 1.5)
                        .foregroundStyle(item.0.color)
                        .cornerRadius(3)
                }
                .frame(width: 130, height: 130)
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(data.prefix(8), id: \.0) { c, bytes in
                        Button { selection = .category(c) } label: {
                            HStack(spacing: 6) {
                                Circle().fill(c.color).frame(width: 8, height: 8)
                                Text(c.rawValue).lineLimit(1).truncationMode(.tail)
                                Spacer(minLength: 6)
                                Text(bytes.bytesString).monospacedDigit().foregroundStyle(.secondary)
                                    .lineLimit(1).fixedSize()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .font(.callout)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private var suggestions: some View {
        let safe = store.findings.filter { $0.safety == .safe && $0.action.isCleanable }
        let tips = buildTips()
        return VStack(alignment: .leading, spacing: 12) {
            Text("Suggestions").font(.headline)
            ForEach(tips, id: \.self) { tip in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lightbulb").foregroundStyle(.yellow)
                    Text(tip).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Button {
                pendingClean = safe
            } label: {
                Label("Clean all safe items (\(store.total(safety: .safe).bytesString))", systemImage: "sparkles")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .disabled(safe.isEmpty || store.isScanning || store.isCleaning)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func buildTips() -> [String] {
        var tips: [String] = []
        let build = store.total(.buildOutputs)
        if build > 1_000_000_000 {
            tips.append("\(build.bytesString) of build outputs in your projects. They rebuild on the next build.")
        }
        let inactiveDeps = store.findings(in: .dependencies).filter { $0.safety == .safe }
        if !inactiveDeps.isEmpty {
            let projects = Set(inactiveDeps.compactMap(\.project)).count
            tips.append("\(projects) inactive project(s) keep \(inactiveDeps.reduce(Int64(0)) { $0 + $1.bytes }.bytesString) of installed dependencies.")
        }
        let wt = store.findings(in: .worktrees)
        if !wt.isEmpty {
            tips.append("\(wt.count) git worktree(s) use \(wt.reduce(Int64(0)) { $0 + $1.bytes }.bytesString). Remove the ones whose branches are merged.")
        }
        let sim = store.total(.xcode, safety: .safe)
        if sim > 2_000_000_000 { tips.append("Xcode and simulators can give back \(sim.bytesString).") }
        let trash = store.total(.trash)
        if trash > 500_000_000 { tips.append("The Trash still holds \(trash.bytesString).") }
        if store.volume.fractionUsed > 0.9 { tips.append("Your disk is over 90% full. macOS slows down and updates can fail below ~10% free.") }
        if tips.isEmpty { tips.append("Nothing big stands out. Check the Space Map for large personal folders.") }
        return Array(tips.prefix(5))
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Biggest items").font(.headline)
            VStack(spacing: 0) {
                ForEach(store.topFindings) { f in
                    FindingRow(finding: f, selected: nil)
                    if f.id != store.topFindings.last?.id { Divider() }
                }
            }
            .padding(.horizontal, 12)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct CleanRequest: Identifiable {
    let id = UUID()
    let items: [Finding]
}
