import AppKit

/// Identifies a file system object so we can tell if a path now points at something else.
struct FileIdentity: Hashable, Sendable {
    let device: UInt64
    let inode: UInt64

    static func of(_ url: URL) -> FileIdentity? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        return FileIdentity(device: UInt64(st.st_dev), inode: UInt64(st.st_ino))
    }
}

/// Who uses a cache, so we can skip it while that app or tool is running.
struct Owner: Hashable, Sendable {
    var name: String
    /// Matches running GUI apps whose bundle ID starts with this (case-insensitive).
    var bundlePrefix: String? = nil
    /// Arguments for `pgrep` that match the tool's process (e.g. ["-x", "uv"]).
    var pgrep: [String]? = nil
}

/// Checks done right before anything is deleted. Each returns a reason to refuse, or nil.
enum Guard {
    static func isSymlink(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
    }

    static func isRegularFile(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG
    }

    static func runningApp(bundlePrefix: String) -> NSRunningApplication? {
        let p = bundlePrefix.lowercased()
        return NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier?.lowercased().hasPrefix(p) == true }
    }

    static func processRunning(_ pgrepArgs: [String]) async -> Bool {
        await Shell.run("/usr/bin/pgrep", pgrepArgs).ok
    }

    /// True when some process has the file open (lsof). Only used for single files; folders would be too slow.
    static func isOpen(_ url: URL) async -> Bool {
        let r = await Shell.run("/usr/sbin/lsof", ["-t", "--", url.path])
        return !r.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func ownerBusy(_ owner: Owner?) async -> String? {
        guard let owner else { return nil }
        if let prefix = owner.bundlePrefix, runningApp(bundlePrefix: prefix) != nil {
            return "\(owner.name) is running. Quit it first, then try again."
        }
        if let args = owner.pgrep, await processRunning(args) {
            return "\(owner.name) is running. Wait for it to finish, then try again."
        }
        return nil
    }

    /// Re-validates a path just before deletion.
    static func pathCheck(_ url: URL, identity: FileIdentity?) async -> String? {
        if isSymlink(url) { return "Skipped: it is a symbolic link." }
        if let identity, let now = FileIdentity.of(url), now != identity {
            return "Skipped: it changed since the scan. Scan again."
        }
        if isRegularFile(url), await isOpen(url) {
            return "Skipped: another app has this file open."
        }
        return nil
    }

    /// Directory of the nearest git repo containing `url`, if any.
    static func gitRoot(containing url: URL, stopAt: URL) -> URL? {
        var cursor = url.deletingLastPathComponent().standardizedFileURL
        let stop = stopAt.standardizedFileURL.pathComponents.count
        while cursor.pathComponents.count >= stop {
            if FileManager.default.fileExists(atPath: cursor.appendingPathComponent(".git").path) { return cursor }
            cursor.deleteLastPathComponent()
        }
        return nil
    }

    /// True when git tracks any file inside `url` (so it is source, not build output).
    static func hasTrackedFiles(_ url: URL, repo: URL) async -> Bool {
        let rel = String(url.standardizedFileURL.path.dropFirst(repo.standardizedFileURL.path.count + 1))
        let r = await Shell.run("git", ["-C", repo.path, "ls-files", "--", rel])
        return r.ok && !r.output.isEmpty
    }
}
