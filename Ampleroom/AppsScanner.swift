import AppKit

struct InstalledApp: Identifiable, Hashable, Sendable {
    var id: String { url.path }
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    var bytes: Int64?
    let lastUsed: Date?
    let isApple: Bool
    let isAppStore: Bool
}

struct Leftover: Identifiable, Hashable, Sendable {
    var id: String { url.path }
    let url: URL
    let kind: String
    /// Settings, documents or databases the user might want to keep.
    let isUserData: Bool
    var bytes: Int64
}

enum AppsScanner {
    static let home = URL(fileURLWithPath: NSHomeDirectory())
    static let library = home.appendingPathComponent("Library")

    static var appFolders: [URL] {
        [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
    }

    // MARK: Installed apps

    static func installedApps() -> [InstalledApp] {
        var result: [InstalledApp] = []
        var seen = Set<String>()
        for folder in appFolders {
            for url in bundles(in: folder, depth: 2) {
                guard let app = describe(url), !seen.contains(app.bundleID) || app.bundleID.isEmpty else { continue }
                seen.insert(app.bundleID)
                result.append(app)
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// .app bundles in a folder, looking one level into plain subfolders (e.g. "Adobe Photoshop/").
    static func bundles(in folder: URL, depth: Int) -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) else { return [] }
        var out: [URL] = []
        for item in items {
            let v = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if v?.isSymbolicLink == true { continue }
            if item.pathExtension == "app" {
                out.append(item)
            } else if v?.isDirectory == true && depth > 1 {
                out.append(contentsOf: bundles(in: item, depth: depth - 1))
            }
        }
        return out
    }

    static func describe(_ url: URL) -> InstalledApp? {
        let bundle = Bundle(url: url)
        let info = bundle?.infoDictionary ?? [:]
        let id = bundle?.bundleIdentifier ?? ""
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let version = (info["CFBundleShortVersionString"] as? String) ?? ""
        let lastUsed = NSMetadataItem(url: url)?.value(forAttribute: "kMDItemLastUsedDate") as? Date
        let mas = FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path)
        let fileName = url.deletingPathExtension().lastPathComponent
        return InstalledApp(url: url, name: fileName.isEmpty ? name : fileName,
                            bundleID: id, version: version, bytes: nil, lastUsed: lastUsed,
                            isApple: id.hasPrefix("com.apple."), isAppStore: mas)
    }

    // MARK: Leftovers of an installed app

    /// Files in ~/Library that belong to the app, found by bundle ID and (carefully) by name.
    static func leftovers(for app: InstalledApp) async -> [Leftover] {
        let fm = FileManager.default
        let b = app.bundleID
        let n = app.name
        var found: [(URL, String, Bool)] = []

        func add(_ rel: String, _ kind: String, userData: Bool) {
            let u = library.appendingPathComponent(rel)
            if fm.fileExists(atPath: u.path) && !Guard.isSymlink(u) { found.append((u, kind, userData)) }
        }
        func scan(_ folder: String, _ kind: String, userData: Bool, match: (String) -> Bool) {
            let dir = library.appendingPathComponent(folder)
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where match(name) {
                let u = dir.appendingPathComponent(name)
                if !Guard.isSymlink(u) { found.append((u, kind, userData)) }
            }
        }

        if !b.isEmpty {
            add("Application Support/\(b)", "App data", userData: true)
            add("Containers/\(b)", "Sandboxed app data", userData: true)
            scan("Group Containers", "Shared app data", userData: true) { $0.hasSuffix(b) || $0.hasSuffix(b + ".shared") }
            add("Caches/\(b)", "Cache", userData: false)
            add("HTTPStorages/\(b)", "Web cache", userData: false)
            add("HTTPStorages/\(b).binarycookies", "Cookies", userData: false)
            add("WebKit/\(b)", "Web data", userData: false)
            add("Saved Application State/\(b).savedState", "Saved window state", userData: false)
            add("Application Scripts/\(b)", "Scripts", userData: false)
            add("Cookies/\(b).binarycookies", "Cookies", userData: false)
            add("Logs/\(b)", "Logs", userData: false)
            scan("Preferences", "Preferences", userData: false) { $0 == "\(b).plist" || ($0.hasPrefix("\(b).") && $0.hasSuffix(".plist")) }
            scan("LaunchAgents", "Login item", userData: false) { $0.contains(b) && $0.hasSuffix(".plist") }
        }
        // Name-based folders only for distinctive names, to avoid matching unrelated apps.
        if n.count >= 4 && !app.isApple {
            add("Application Support/\(n)", "App data", userData: true)
            add("Caches/\(n)", "Cache", userData: false)
            add("Logs/\(n)", "Logs", userData: false)
        }

        // De-duplicate and size.
        var unique: [String: (URL, String, Bool)] = [:]
        for f in found { unique[f.0.standardizedFileURL.path] = f }
        return await withTaskGroup(of: Leftover.self) { group in
            for (_, f) in unique {
                group.addTask { Leftover(url: f.0, kind: f.1, isUserData: f.2, bytes: await Shell.diskUsage(f.0)) }
            }
            var out: [Leftover] = []
            for await l in group { out.append(l) }
            return out.sorted { $0.bytes > $1.bytes }
        }
    }

    // MARK: Leftovers of removed apps

    private static let bundleIDPattern = try! NSRegularExpression(pattern: "^[A-Za-z0-9-]+\\.[A-Za-z0-9-]+\\.[A-Za-z0-9.-]+$")

    static func looksLikeBundleID(_ s: String) -> Bool {
        bundleIDPattern.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// Lowercased ID without wrappers like "maccatalyst." or "group.".
    static func normalized(_ id: String) -> String {
        var s = id.lowercased()
        for prefix in ["maccatalyst.", "group."] where s.hasPrefix(prefix) { s.removeFirst(prefix.count) }
        return s
    }

    /// True when `id` belongs to one of the installed apps: same ID, or one is a dotted prefix of the other
    /// ("md.obsidian" owns "md.obsidian.quicklook"; "com.foo.app.helper" belongs to "com.foo.app").
    static func isInstalled(_ id: String, installed: Set<String>) -> Bool {
        let n = normalized(id)
        let parts = n.split(separator: ".")
        // Walk up the candidate's own prefixes ("a.b.c.d" → "a.b.c" → "a.b").
        for k in stride(from: parts.count, through: 2, by: -1) where installed.contains(parts.prefix(k).joined(separator: ".")) {
            return true
        }
        // An installed app nested under this ID ("com.foo" folder while "com.foo.app" is installed).
        return installed.contains { $0.hasPrefix(n + ".") }
    }

    static func installedIDs() -> Set<String> {
        var ids = Set<String>()
        let folders = appFolders + [URL(fileURLWithPath: "/System/Applications"), URL(fileURLWithPath: "/System/Library/CoreServices")]
        var apps: [URL] = []
        for folder in folders {
            apps += bundles(in: folder, depth: 4)
            apps += aliasedApps(in: folder, depth: 2)
        }
        for url in apps {
            if let id = Bundle(url: url)?.bundleIdentifier { ids.insert(normalized(id)) }
            // Extensions, login items and helpers have their own IDs and their own containers.
            for nested in nestedBundles(in: url) {
                if let id = Bundle(url: nested)?.bundleIdentifier { ids.insert(normalized(id)) }
            }
        }
        return ids
    }

    /// Apps reached through Finder aliases or symlinks (e.g. "/Applications/Adobe Creative Cloud/Adobe Creative Cloud").
    static func aliasedApps(in folder: URL, depth: Int) -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isAliasFileKey, .isSymbolicLinkKey, .isDirectoryKey], options: [.skipsHiddenFiles]) else { return [] }
        var out: [URL] = []
        for item in items {
            let v = try? item.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey, .isDirectoryKey])
            if v?.isAliasFile == true || v?.isSymbolicLink == true {
                if let target = try? URL(resolvingAliasFileAt: item), target.pathExtension == "app" { out.append(target) }
            } else if v?.isDirectory == true && item.pathExtension != "app" && depth > 1 {
                out += aliasedApps(in: item, depth: depth - 1)
            }
        }
        return out
    }

    static func nestedBundles(in app: URL) -> [URL] {
        let fm = FileManager.default
        let places = ["Contents/PlugIns", "Contents/Library/LoginItems", "Contents/Library/SystemExtensions",
                      "Contents/Library/LaunchServices", "Contents/Helpers", "Contents/Frameworks", "Contents/Extensions"]
        var out: [URL] = []
        for rel in places {
            let dir = app.appendingPathComponent(rel)
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
                let ext = (name as NSString).pathExtension
                if ["appex", "app", "systemextension", "xpc"].contains(ext) { out.append(dir.appendingPathComponent(name)) }
            }
        }
        return out
    }

    /// Folders in ~/Library named after a bundle ID that no installed app has.
    static func orphanCandidates() -> [Candidate] {
        let installed = installedIDs()
        let fm = FileManager.default
        let places: [(String, String, Safety)] = [
            ("Containers", "Sandboxed app data", .review),
            ("Application Support", "App data", .review),
            ("Caches", "Cache", .safe),
            ("HTTPStorages", "Web cache", .safe),
            ("WebKit", "Web data", .safe),
            ("Saved Application State", "Saved window state", .safe),
        ]
        var out: [Candidate] = []
        for (folder, kind, safety) in places {
            let dir = library.appendingPathComponent(folder)
            for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
                let id = name.replacingOccurrences(of: ".savedState", with: "")
                guard looksLikeBundleID(id), !id.lowercased().hasPrefix("com.apple."),
                      !isInstalled(id, installed: installed) else { continue }
                // Apps installed somewhere else (external drive, Setapp, Downloads) are still registered with Launch Services.
                if NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil { continue }
                let url = dir.appendingPathComponent(name)
                if Guard.isSymlink(url) { continue }
                out.append(Candidate(
                    title: "\(id) · \(kind)",
                    url: url,
                    category: .leftovers,
                    safety: safety,
                    reason: "No installed app with this ID was found, so this is likely left over from an app you removed. If you still use that app from another location, keep it.",
                    lastActive: (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                    action: .remove(url),
                    minBytes: 20 * 1_048_576
                ))
            }
        }
        return out
    }
}
