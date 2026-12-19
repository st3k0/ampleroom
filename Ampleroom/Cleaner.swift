import AppKit

/// Performs deletions. Every path goes through `isAllowed` and `Guard` right before it is touched.
enum Cleaner {
    private static let protectedNames: Set<String> = [
        "Desktop", "Documents", "Downloads", "Library", "Pictures", "Movies", "Music", "Applications", "Public",
        ".ssh", ".gnupg", ".config", "Mobile Documents",
    ]

    /// Only paths strictly inside the home folder, never a top-level personal folder itself.
    /// The one exception is app bundles in /Applications, which are moved to the Trash via Finder.
    static func isAllowed(_ url: URL, contentsOnly: Bool = false, recycle: Bool = false) -> Bool {
        let path = url.standardizedFileURL.path
        if recycle {
            let isApp = url.pathExtension == "app"
            let inApps = path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/")
            if isApp && inApps { return true }
        }
        let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.pathComponents
        let comps = url.standardizedFileURL.pathComponents
        guard comps.count > home.count, Array(comps.prefix(home.count)) == home else { return false }
        let topLevel = comps.count == home.count + 1
        if topLevel && !contentsOnly && protectedNames.contains(comps.last!) { return false }
        if topLevel && contentsOnly && comps.last != ".Trash" { return false }
        // Never delete a protected folder directly under ~/Library (e.g. ~/Library/Mobile Documents).
        if comps.count == home.count + 2 && comps[home.count] == "Library" && protectedNames.contains(comps.last!) { return false }
        return true
    }

    struct Outcome: Sendable {
        var error: String?
        var method: String
    }

    static func perform(_ item: Finding, toTrash: Bool) async -> Outcome {
        if let busy = await Guard.ownerBusy(item.owner) { return Outcome(error: busy, method: "Skipped") }
        let fm = FileManager.default

        func delete(_ url: URL, identity: FileIdentity?) async -> String? {
            if let refusal = await Guard.pathCheck(url, identity: identity) { return refusal }
            do {
                if toTrash { try fm.trashItem(at: url, resultingItemURL: nil) } else { try fm.removeItem(at: url) }
                return nil
            } catch {
                guard !toTrash else { return error.localizedDescription }
                // Fall back to rm for read-only files (e.g. Go module cache).
                let r = await Shell.run("/bin/rm", ["-rf", url.path])
                return r.ok ? nil : (r.error.isEmpty ? error.localizedDescription : r.error)
            }
        }
        let fileMethod = toTrash ? "Moved to Trash" : "Deleted"

        switch item.action {
        case .remove(let url):
            guard isAllowed(url) else { return Outcome(error: "Refused: path is outside the allowed area.", method: fileMethod) }
            return Outcome(error: await delete(url, identity: item.identity), method: fileMethod)

        case .removeContents(let url):
            guard isAllowed(url, contentsOnly: true) else { return Outcome(error: "Refused: path is outside the allowed area.", method: fileMethod) }
            if Guard.isSymlink(url) { return Outcome(error: "Skipped: it is a symbolic link.", method: fileMethod) }
            let kids = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
            var errors: [String] = []
            for k in kids { if let e = await delete(k, identity: nil) { errors.append(e) } }
            return Outcome(error: errors.isEmpty ? nil : "\(errors.count) item(s) failed: \(errors.first!)", method: fileMethod)

        case .removeItems(let urls):
            var errors: [String] = []
            for u in urls {
                guard isAllowed(u) else { errors.append("Refused \(u.lastPathComponent)"); continue }
                if let e = await delete(u, identity: nil) { errors.append(e) }
            }
            return Outcome(error: errors.isEmpty ? nil : "\(errors.count) item(s) failed: \(errors.first!)", method: fileMethod)

        case .toolOrRemove(let cmd, let url):
            if Shell.which(cmd[0]) != nil {
                let r = await Shell.run(cmd[0], Array(cmd.dropFirst()))
                if r.ok { return Outcome(error: nil, method: "Command") }
            }
            // Tool missing or failed: fall back to deleting the folder.
            guard isAllowed(url) else { return Outcome(error: "Refused: path is outside the allowed area.", method: fileMethod) }
            return Outcome(error: await delete(url, identity: item.identity), method: fileMethod)

        case .recycle(let url):
            guard isAllowed(url, recycle: true) else { return Outcome(error: "Refused: path is outside the allowed area.", method: "Moved to Trash") }
            return Outcome(error: await recycle([url]), method: "Moved to Trash")

        case .commands(let cmds):
            for cmd in cmds {
                let r = await Shell.run(cmd[0], Array(cmd.dropFirst()))
                // `simctl shutdown all` fails when nothing is booted; that's fine.
                if !r.ok && !cmd.contains("shutdown") {
                    return Outcome(error: (r.error.isEmpty ? r.output : r.error).trimmingCharacters(in: .whitespacesAndNewlines), method: "Command")
                }
            }
            return Outcome(error: nil, method: "Command")

        case .revealOnly:
            return Outcome(error: "This item can only be revealed in Finder.", method: "—")
        }
    }

    /// Moves items to the Trash the way Finder does (asks for an admin password when needed).
    @MainActor
    static func recycle(_ urls: [URL]) async -> String? {
        for u in urls where Guard.isSymlink(u) && u.pathExtension != "app" {
            return "Skipped \(u.lastPathComponent): it is a symbolic link."
        }
        return await withCheckedContinuation { cont in
            NSWorkspace.shared.recycle(urls) { _, error in
                cont.resume(returning: error?.localizedDescription)
            }
        }
    }
}
