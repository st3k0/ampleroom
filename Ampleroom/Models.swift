import SwiftUI

/// Who Ampleroom is set up for. Everyday mode hides developer-only findings and skips scanning project folders.
enum UserMode: String, CaseIterable, Identifiable {
    case everyday, developer
    var id: String { rawValue }
    var label: String { self == .developer ? "Developer" : "Everyday" }
}

enum Safety: Int, Comparable, CaseIterable, Sendable {
    case safe, review, personal

    static func < (a: Safety, b: Safety) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .safe: "Safe"
        case .review: "Review"
        case .personal: "Personal"
        }
    }

    var explanation: String {
        switch self {
        case .safe: "Regenerated automatically. Deleting only costs a rebuild or re-download."
        case .review: "Probably removable, but check that you no longer need it."
        case .personal: "Your data or tools. Only remove if you are sure."
        }
    }

    var color: Color {
        switch self {
        case .safe: .green
        case .review: .orange
        case .personal: .red
        }
    }
}

enum Category: String, CaseIterable, Identifiable, Sendable {
    case buildOutputs = "Build Outputs"
    case dependencies = "Dependencies"
    case xcode = "Xcode & Simulators"
    case android = "Android"
    case devCaches = "Developer Caches"
    case appCaches = "App Caches"
    case docker = "Docker"
    case worktrees = "Git Worktrees"
    case aiModels = "AI Models"
    case leftovers = "Removed Apps' Leftovers"
    case downloads = "Downloads & Installers"
    case logs = "Logs"
    case mailAttachments = "Mail Attachments"
    case appData = "Large App Data"
    case trash = "Trash"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .buildOutputs: "hammer"
        case .dependencies: "shippingbox"
        case .xcode: "iphone"
        case .android: "apps.iphone"
        case .devCaches: "terminal"
        case .appCaches: "archivebox"
        case .docker: "cube.box"
        case .worktrees: "arrow.triangle.branch"
        case .aiModels: "brain"
        case .leftovers: "square.stack.3d.up.slash"
        case .downloads: "arrow.down.circle"
        case .logs: "doc.text"
        case .mailAttachments: "paperclip"
        case .appData: "folder.badge.gearshape"
        case .trash: "trash"
        }
    }

    var color: Color {
        switch self {
        case .buildOutputs: .blue
        case .dependencies: .indigo
        case .xcode: .cyan
        case .android: .green
        case .devCaches: .teal
        case .appCaches: .mint
        case .docker: .purple
        case .worktrees: .orange
        case .aiModels: .pink
        case .leftovers: .red
        case .downloads: .yellow
        case .logs: .secondary
        case .mailAttachments: .blue
        case .appData: .brown
        case .trash: .gray
        }
    }

    var summary: String {
        switch self {
        case .buildOutputs: "Compiled output from Rust, Gradle, Xcode and JS builds inside your projects."
        case .dependencies: "Installed packages (node_modules, Pods, virtualenvs). Restored with npm/pod/pip install."
        case .xcode: "Simulator devices and runtimes, DerivedData, device support files and archives."
        case .android: "Emulator images, NDK versions and SDK system images."
        case .devCaches: "Package manager and toolchain caches (Gradle, npm, uv, cargo...)."
        case .appCaches: "Caches that apps keep in ~/Library/Caches."
        case .docker: "Unused images, build cache and volumes."
        case .worktrees: "Extra checkouts made with `git worktree`, by you, an IDE or an AI coding agent. Check their branches are merged first."
        case .aiModels: "Downloaded AI models. Large, but re-downloading them is slow."
        case .leftovers: "Data left behind by apps that are no longer installed."
        case .downloads: "Big or old files in Downloads, unfinished downloads, and installers on your Mac."
        case .logs: "Log files written by apps. Only useful for troubleshooting."
        case .mailAttachments: "Copies of email attachments you opened in Mail. The originals stay in your mailbox."
        case .appData: "Large data folders of installed apps. Shown for information only."
        case .trash: "Files already in the Trash still use space until it is emptied."
        }
    }
}

enum CleanAction: Hashable, Sendable {
    /// Delete the item itself.
    case remove(URL)
    /// Delete everything inside the folder but keep the folder.
    case removeContents(URL)
    /// Run shell commands (tool name, arguments).
    case commands([[String]])
    /// Delete several specific items (e.g. old files inside a folder).
    case removeItems([URL])
    /// Run the tool's own cleanup command; delete the folder if the tool isn't installed.
    case toolOrRemove([String], URL)
    /// Move to the Trash through Finder (handles admin-owned apps).
    case recycle(URL)
    /// Not cleanable from the app; only revealed.
    case revealOnly

    var isCleanable: Bool {
        if case .revealOnly = self { return false }
        return true
    }

    var isFileDeletion: Bool {
        switch self {
        case .remove, .removeContents, .removeItems: true
        default: false
        }
    }

    var commandDescription: String? {
        switch self {
        case .commands(let cmds): return cmds.map { $0.joined(separator: " ") }.joined(separator: " && ")
        case .toolOrRemove(let cmd, _): return cmd.joined(separator: " ")
        default: return nil
        }
    }
}

struct Finding: Identifiable, Hashable, Sendable {
    let id = UUID()
    var title: String
    var url: URL?
    var bytes: Int64
    var category: Category
    var safety: Safety
    var reason: String
    var project: String?
    var lastActive: Date?
    var action: CleanAction
    var owner: Owner? = nil
    var identity: FileIdentity? = nil

    var path: String {
        guard let url else { return "" }
        return url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

/// A finding before its size is known.
struct Candidate: Sendable {
    var title: String
    var url: URL
    var category: Category
    var safety: Safety
    var reason: String
    var project: String? = nil
    var lastActive: Date? = nil
    var action: CleanAction
    var owner: Owner? = nil
    var knownBytes: Int64? = nil
    var minBytes: Int64 = 20 * 1_048_576
}

struct VolumeInfo: Sendable {
    var total: Int64 = 0
    var available: Int64 = 0
    var importantAvailable: Int64 = 0
    var used: Int64 { total - available }
    var fractionUsed: Double { total > 0 ? Double(used) / Double(total) : 0 }

    static func current() -> VolumeInfo {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let v = try? url.resourceValues(forKeys: keys) else { return VolumeInfo() }
        return VolumeInfo(
            total: Int64(v.volumeTotalCapacity ?? 0),
            available: Int64(v.volumeAvailableCapacity ?? 0),
            importantAvailable: v.volumeAvailableCapacityForImportantUsage ?? 0
        )
    }
}

extension Int64 {
    var bytesString: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}

extension Date {
    var relative: String {
        if abs(timeIntervalSinceNow) < 60 { return "just now" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: self, relativeTo: Date())
    }

    var daysAgo: Int {
        Calendar.current.dateComponents([.day], from: self, to: Date()).day ?? 0
    }
}

extension Int64 {
    /// Compact size for the menu bar, e.g. "199 GB".
    var shortBytes: String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useGB, .useTB]
        f.allowsNonnumericFormatting = false
        f.isAdaptive = self < 10_000_000_000   // one decimal below 10 GB
        return f.string(fromByteCount: self)
    }
}
