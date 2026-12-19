import AppKit

/// Finds cleanup candidates. Sizes are computed later by the store.
final class Scanner: @unchecked Sendable {
    let home = URL(fileURLWithPath: NSHomeDirectory())
    let fm = FileManager.default
    let projectRoots: [URL]
    let developer: Bool
    private var claimed = Set<String>()
    private var activityCache: [String: Date] = [:]
    private var out: [Candidate] = []

    init(projectRoots: [URL], developer: Bool = true) {
        self.projectRoots = projectRoots
        self.developer = developer
    }

    static let defaultProjectRootNames = ["Apps", "Projects", "Developer", "Code", "dev", "src", "PycharmProjects", "IdeaProjects", "Documents/GitHub", "Sites"]

    func run(progress: @Sendable (String) -> Void) async -> [Candidate] {
        // AI models first, so the generic ~/.cache rule doesn't claim model folders.
        progress("Checking AI models…")
        aiModels()
        if developer {
            progress("Scanning project folders…")
            for root in projectRoots { walkProjects(root, root: root, depth: 0) }
            progress("Checking Xcode and simulators…")
            xcode()
            await simulatorRuntimes()
            progress("Checking Android SDK…")
            android()
            progress("Checking developer caches…")
            devCaches()
        }
        progress("Looking for leftovers of removed apps…")
        for c in AppsScanner.orphanCandidates() { add(c) }
        progress("Checking app caches and logs…")
        libraryCaches()
        logs()
        mailAttachments()
        if developer {
            progress("Checking Docker…")
            await docker()
        }
        progress("Checking downloads and trash…")
        downloads()
        installers()
        appData()
        trash()
        if developer {
            progress("Checking build folders against git…")
            await dropGitTracked()
        }
        return out
    }

    // MARK: - Helpers

    private func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }

    private func children(_ url: URL) -> [URL] {
        (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey], options: [])) ?? []
    }

    private func isDir(_ url: URL) -> Bool {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return v?.isDirectory == true && v?.isSymbolicLink != true
    }

    private func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private func add(_ c: Candidate) {
        let key = c.url.standardizedFileURL.path
        guard !claimed.contains(key) else { return }
        claimed.insert(key)
        out.append(c)
    }

    /// True if this folder is inside, or contains, something already suggested.
    private func overlapsClaimed(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        return claimed.contains { $0 == p || $0.hasPrefix(p + "/") || p.hasPrefix($0 + "/") }
    }

    private func addIfExists(_ rel: String, _ title: String, _ category: Category, _ safety: Safety, _ reason: String, action: CleanAction? = nil, minMB: Int64 = 100) {
        let url = home.appendingPathComponent(rel)
        guard exists(url) else { return }
        add(Candidate(title: title, url: url, category: category, safety: safety, reason: reason, action: action ?? .remove(url), minBytes: minMB * 1_048_576))
    }

    // MARK: - Projects

    private static let skipDescend: Set<String> = [
        ".git", "node_modules", "Pods", ".venv", "venv", "__pycache__", "Library", ".Trash", "Carthage", ".idea", ".vscode",
    ]

    private func walkProjects(_ dir: URL, root: URL, depth: Int) {
        guard depth <= 7 else { return }
        let entries = children(dir)
        let names = Set(entries.map(\.lastPathComponent))
        for e in entries where isDir(e) {
            let name = e.lastPathComponent
            if name == ".git" { continue }
            if let wt = linkedWorktree(e) {
                // A checkout made by a tool, or one left untouched, is suggested as a whole.
                // A recently used worktree of your own is treated like any project (its build folders are offered instead).
                let byTool = e.path.hasPrefix(wt.repo.path + "/") || Self.worktreeMakers.contains { e.path.contains($0.0) }
                let days = (gitActivity(e) ?? modified(e))?.daysAgo ?? Int.max
                if byTool || days > 14 {
                    addWorktree(e, wt)
                    continue
                }
            }
            if let c = classify(e, name: name, parent: dir, siblings: names, root: root) {
                add(c)
                continue
            }
            if Self.skipDescend.contains(name) { continue }
            walkProjects(e, root: root, depth: depth + 1)
        }
    }

    private func classify(_ url: URL, name: String, parent: URL, siblings: Set<String>, root: URL) -> Candidate? {
        func has(_ n: String) -> Bool { siblings.contains(n) }
        func hasSuffix(_ s: String) -> Bool { siblings.contains { $0.hasSuffix(s) } }
        let parentName = parent.lastPathComponent
        let isGradle = has("build.gradle") || has("build.gradle.kts") || has("settings.gradle") || has("settings.gradle.kts") || has("gradlew")
        let isXcode = parentName == "ios" || parentName == "macos" || hasSuffix(".xcodeproj") || hasSuffix(".xcworkspace") || has("project.yml") || has("Package.swift")

        var kind: (Category, String)?
        switch name {
        case "target" where has("Cargo.toml"):
            kind = (.buildOutputs, "Rust build output. Rebuilt by the next `cargo build` (first build will be slow).")
        case "build" where isGradle:
            kind = (.buildOutputs, "Gradle/Android build output. Rebuilt on the next build.")
        case "build" where isXcode:
            kind = (.buildOutputs, "Xcode build output. Rebuilt on the next build.")
        case "build" where parentName == ".nitro":
            kind = (.buildOutputs, "Nitro build output. Rebuilt on the next build.")
        case ".gradle" where isGradle:
            kind = (.buildOutputs, "Project-level Gradle cache. Rebuilt on the next build.")
        case ".cxx", ".externalNativeBuild":
            kind = (.buildOutputs, "Android native (C++) build intermediates.")
        case ".build" where has("Package.swift"):
            kind = (.buildOutputs, "Swift Package Manager build output.")
        case "DerivedData", "DerivedData-Release":
            kind = (.buildOutputs, "Xcode DerivedData. Rebuilt on the next build.")
        case _ where [".next", ".nuxt", ".svelte-kit", ".turbo", ".parcel-cache", ".angular", ".expo"].contains(name) && has("package.json"):
            kind = (.buildOutputs, "JavaScript framework build cache.")
        case "node_modules" where has("package.json"),
             "Pods" where has("Podfile") || has("Podfile.lock"):
            kind = (.dependencies, "")
        case _ where (name == ".venv" || name == "venv") && exists(url.appendingPathComponent("pyvenv.cfg")):
            kind = (.dependencies, "")
        default:
            break
        }
        guard let (category, baseReason) = kind else { return nil }

        let (project, active) = projectInfo(for: parent, root: root)
        let days = active?.daysAgo
        var safety: Safety = .safe
        var reason = baseReason
        if category == .dependencies {
            let tool = name == "Pods" ? "pod install" : (name == "node_modules" ? "npm/yarn/bun install" : "pip install")
            if let days, days <= 14 {
                safety = .review
                reason = "Installed dependencies. You worked on this project \(days == 0 ? "today" : "\(days)d ago"); you'd need to run `\(tool)` again."
            } else {
                reason = "Installed dependencies of a project inactive for \(days.map { "\($0) days" } ?? "a while"). Restore with `\(tool)`."
            }
        } else if let days, days > 30 {
            reason += " Project inactive for \(days) days."
        }
        return Candidate(title: name, url: url, category: category, safety: safety, reason: reason,
                         project: project, lastActive: active, action: .remove(url), minBytes: 50 * 1_048_576)
    }

    struct WorktreeInfo { var repo: URL; var branch: String?; var gitDir: URL }

    /// A linked git worktree has a `.git` *file* pointing into `<repo>/.git/worktrees/<name>`.
    /// Submodules also have a `.git` file, but it points into `.git/modules/`, so they are not matched.
    private func linkedWorktree(_ dir: URL) -> WorktreeInfo? {
        let dotGit = dir.appendingPathComponent(".git")
        guard Guard.isRegularFile(dotGit),
              let text = try? String(contentsOf: dotGit, encoding: .utf8), text.hasPrefix("gitdir:") else { return nil }
        let raw = text.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
        let gitDir = URL(fileURLWithPath: raw, relativeTo: dir).standardizedFileURL
        guard gitDir.deletingLastPathComponent().lastPathComponent == "worktrees", exists(gitDir) else { return nil }
        // commondir points at the repository's shared .git folder (usually "../..").
        let commonRaw = (try? String(contentsOf: gitDir.appendingPathComponent("commondir"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "../.."
        let common = URL(fileURLWithPath: commonRaw, relativeTo: gitDir.appendingPathComponent("x")).standardizedFileURL
        let repo = common.lastPathComponent == ".git" ? common.deletingLastPathComponent() : common
        let head = (try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let branch = head.hasPrefix("ref: refs/heads/") ? String(head.dropFirst("ref: refs/heads/".count)) : nil
        return WorktreeInfo(repo: repo, branch: branch, gitDir: gitDir)
    }

    /// Folders some tools use for the worktrees they create.
    private static let worktreeMakers: [(String, String)] = [
        ("/.claude/worktrees/", "Claude Code"), ("/.cursor/worktrees/", "Cursor"), ("/.codex/worktrees/", "Codex"),
        ("/conductor/", "Conductor"), ("/.worktrees/", "a worktree manager"),
    ]

    private func addWorktree(_ wt: URL, _ info: WorktreeInfo) {
        let repoName = info.repo.lastPathComponent
        let maker = Self.worktreeMakers.first { wt.path.contains($0.0) }?.1
        var reason = "Git worktree of \(repoName)"
        reason += info.branch.map { " on branch `\($0)`." } ?? " (detached HEAD)."
        if let maker { reason += " Created by \(maker)." }
        reason += " Make sure its branch is merged or pushed. Removed with `git worktree remove`, which refuses if it has uncommitted changes."
        add(Candidate(
            title: info.branch ?? wt.lastPathComponent,
            url: wt,
            category: .worktrees,
            safety: .review,
            reason: reason,
            project: repoName,
            lastActive: gitActivity(wt) ?? modified(wt),
            action: .commands([["git", "-C", info.repo.path, "worktree", "remove", wt.path]]),
            minBytes: 20 * 1_048_576
        ))
    }

    /// Project name (first folder under the root) and its last activity.
    private func projectInfo(for dir: URL, root: URL) -> (String?, Date?) {
        let rootComps = root.standardizedFileURL.pathComponents
        let comps = dir.standardizedFileURL.pathComponents
        guard comps.count > rootComps.count else { return (nil, nil) }
        var projectURL = root
        for c in comps[rootComps.count..<min(comps.count, rootComps.count + 1)] { projectURL.appendPathComponent(c) }
        // Prefer the nearest git repo between dir and the project folder (handles monorepos and worktrees).
        var cursor = dir.standardizedFileURL
        var repo = projectURL
        while cursor.pathComponents.count > rootComps.count {
            if exists(cursor.appendingPathComponent(".git")) { repo = cursor; break }
            cursor.deleteLastPathComponent()
        }
        let key = repo.path
        if let cached = activityCache[key] { return (projectURL.lastPathComponent, cached) }
        let date = gitActivity(repo) ?? newestTopLevel(repo)
        if let date { activityCache[key] = date }
        return (projectURL.lastPathComponent, date)
    }

    private func gitActivity(_ repo: URL) -> Date? {
        let git = repo.appendingPathComponent(".git")
        var gitDir = git
        if !isDir(git), let text = try? String(contentsOf: git, encoding: .utf8), text.hasPrefix("gitdir:") {
            gitDir = URL(fileURLWithPath: text.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let dates = ["index", "HEAD", "logs/HEAD", "FETCH_HEAD"].compactMap { modified(gitDir.appendingPathComponent($0)) }
        return dates.max()
    }

    private func newestTopLevel(_ dir: URL) -> Date? {
        children(dir).compactMap { modified($0) }.max()
    }

    // MARK: - Xcode

    private func xcode() {
        addIfExists("Library/Developer/Xcode/DerivedData", "Xcode DerivedData", .xcode, .safe,
                    "Build intermediates for all Xcode projects. Rebuilt automatically.",
                    action: .removeContents(home.appendingPathComponent("Library/Developer/Xcode/DerivedData")))
        let devices = home.appendingPathComponent("Library/Developer/CoreSimulator/Devices")
        if exists(devices) {
            add(Candidate(title: "Simulator devices", url: devices, category: .xcode, safety: .safe,
                          reason: "Apps and data installed on every simulator. Erasing keeps the devices but resets them, and removes devices whose runtime is gone.",
                          action: .commands([["xcrun", "simctl", "shutdown", "all"], ["xcrun", "simctl", "delete", "unavailable"], ["xcrun", "simctl", "erase", "all"]]),
                          minBytes: 500 * 1_048_576))
        }
        addIfExists("Library/Developer/CoreSimulator/Caches", "Simulator caches", .xcode, .safe, "Simulator dyld and runtime caches.",
                    action: .removeContents(home.appendingPathComponent("Library/Developer/CoreSimulator/Caches")))
        addIfExists("Library/Developer/Xcode/Archives", "Xcode Archives", .xcode, .review,
                    "Archived app builds. Keep the ones for released versions if you need to symbolicate crash reports.")
        addIfExists("Library/Developer/Xcode/DocumentationCache", "Documentation cache", .xcode, .safe, "Downloaded documentation cache.")

        for kind in ["iOS", "watchOS", "tvOS", "visionOS", "macOS"] {
            let dir = home.appendingPathComponent("Library/Developer/Xcode/\(kind) DeviceSupport")
            let entries = children(dir).filter(isDir)
            // Keep the newest folder per device model.
            let groups = Dictionary(grouping: entries) { $0.lastPathComponent.split(separator: " ").first.map(String.init) ?? "" }
            for (_, list) in groups {
                let sorted = list.sorted { (modified($0) ?? .distantPast) > (modified($1) ?? .distantPast) }
                for (i, url) in sorted.enumerated() {
                    add(Candidate(title: "\(kind) DeviceSupport: \(url.lastPathComponent)", url: url, category: .xcode,
                                  safety: i == 0 ? .review : .safe,
                                  reason: i == 0 ? "Most recent debug symbols for this device. Needed to debug on it; re-created when you connect it."
                                                 : "Debug symbols for an older OS version of this device. Re-created if needed.",
                                  lastActive: modified(url), action: .remove(url), minBytes: 100 * 1_048_576))
                }
            }
        }
    }

    private func simulatorRuntimes() async {
        let r = await Shell.run("xcrun", ["simctl", "runtime", "list", "-j"])
        guard r.ok, let data = r.output.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return }
        struct RT { var id, platform, version, build, path: String; var size: Int64; var lastUsed: Date? }
        let iso = ISO8601DateFormatter()
        let runtimes: [RT] = json.values.compactMap { d in
            guard let id = d["identifier"] as? String else { return nil }
            return RT(id: id,
                      platform: d["platformIdentifier"] as? String ?? "",
                      version: d["version"] as? String ?? "?",
                      build: d["build"] as? String ?? "",
                      path: d["path"] as? String ?? "/",
                      size: (d["sizeBytes"] as? NSNumber)?.int64Value ?? 0,
                      lastUsed: (d["lastUsedAt"] as? String).flatMap { iso.date(from: $0) })
        }
        for (_, list) in Dictionary(grouping: runtimes, by: \.platform) {
            let sorted = list.sorted {
                let c = $0.version.compare($1.version, options: .numeric)
                if c != .orderedSame { return c == .orderedDescending }
                return ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast)
            }
            for (i, rt) in sorted.enumerated() {
                let platform = rt.platform.replacingOccurrences(of: "com.apple.platform.", with: "")
                add(Candidate(title: "Simulator runtime \(rt.version) (\(rt.build)) · \(platform)", url: URL(fileURLWithPath: rt.path),
                              category: .xcode, safety: i == 0 ? .review : .safe,
                              reason: i == 0 ? "Newest runtime for this platform. Your simulators need it."
                                             : "Older or duplicate runtime. Can be re-downloaded from Xcode › Settings › Components.",
                              lastActive: rt.lastUsed, action: .commands([["xcrun", "simctl", "runtime", "delete", rt.id]]),
                              knownBytes: rt.size, minBytes: 0))
            }
        }
    }

    // MARK: - Android

    private func android() {
        for avd in children(home.appendingPathComponent(".android/avd")) where avd.pathExtension == "avd" {
            add(Candidate(title: "Emulator: \(avd.deletingPathExtension().lastPathComponent)", url: avd, category: .android, safety: .review,
                          reason: "Android emulator disk image. Delete unused ones from Android Studio's Device Manager or here.",
                          lastActive: modified(avd), action: .remove(avd), minBytes: 200 * 1_048_576))
        }
        let sdk = home.appendingPathComponent("Library/Android/sdk")
        let ndks = children(sdk.appendingPathComponent("ndk")).filter(isDir)
            .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
        for (i, ndk) in ndks.enumerated() {
            add(Candidate(title: "NDK \(ndk.lastPathComponent)", url: ndk, category: .android, safety: i == 0 ? .review : .safe,
                          reason: i == 0 ? "Newest installed NDK." : "Older NDK version. Gradle re-downloads it if a project pins it.",
                          action: .remove(ndk), minBytes: 100 * 1_048_576))
        }
        for api in children(sdk.appendingPathComponent("system-images")).filter(isDir) {
            add(Candidate(title: "System image \(api.lastPathComponent)", url: api, category: .android, safety: .review,
                          reason: "Emulator system image. Needed only by emulators using this API level.",
                          action: .remove(api), minBytes: 200 * 1_048_576))
        }
        addIfExists(".android/cache", "Android cache", .android, .safe, "Android tooling cache.")
    }

    // MARK: - Developer caches

    private func devCaches() {
        let safe: [(String, String, String)] = [
            (".gradle/caches", "Gradle caches", "Downloaded dependencies and build cache. Re-downloaded on the next build."),
            (".gradle/wrapper/dists", "Gradle distributions", "Gradle versions downloaded by wrappers. Re-downloaded when needed."),
            (".gradle/daemon", "Gradle daemon logs", "Gradle daemon logs and state."),
            (".npm/_cacache", "npm cache", "npm download cache."),
            (".yarn/berry/cache", "Yarn cache", "Yarn download cache."),
            ("Library/Caches/Yarn", "Yarn cache", "Yarn download cache."),
            (".bun/install/cache", "Bun cache", "Bun download cache."),
            ("Library/pnpm/store", "pnpm store", "pnpm content store. Re-downloaded on install."),
            (".cache/uv", "uv cache", "Python packages cached by uv."),
            (".cache/pip", "pip cache", "Python packages cached by pip."),
            ("Library/Caches/pip", "pip cache", "Python packages cached by pip."),
            (".cargo/registry", "Cargo registry", "Downloaded Rust crates. Re-downloaded on build."),
            (".cocoapods/repos", "CocoaPods specs", "CocoaPods spec repos."),
            ("Library/Caches/CocoaPods", "CocoaPods cache", "Downloaded pods."),
            ("Library/Caches/Homebrew", "Homebrew cache", "Downloaded bottles. Same as `brew cleanup`."),
            (".m2/repository", "Maven repository", "Downloaded Maven dependencies."),
            ("Library/Caches/JetBrains", "JetBrains caches", "IDE indexes and caches. Rebuilt when the IDE reopens a project."),
            ("Library/Caches/ms-playwright", "Playwright browsers", "Browsers downloaded by Playwright. Re-installed with `npx playwright install`."),
            ("Library/Caches/node-gyp", "node-gyp headers", "Node headers for native modules."),
            (".expo", "Expo cache", "Expo CLI cache."),
        ]
        for (rel, title, reason) in safe {
            addIfExists(rel, title, .devCaches, .safe, reason)
        }
        // Prefer each tool's own cleanup command; fall back to deleting if the tool is missing.
        let tools: [(String, [String], Owner?)] = [
            (".npm/_cacache", ["npm", "cache", "clean", "--force"], nil),
            ("Library/pnpm/store", ["pnpm", "store", "prune"], Owner(name: "pnpm", pgrep: ["-x", "pnpm"])),
            (".cache/uv", ["uv", "cache", "clean"], Owner(name: "uv", pgrep: ["-x", "uv"])),
            (".bun/install/cache", ["bun", "pm", "cache", "rm"], Owner(name: "Bun", pgrep: ["-x", "bun"])),
            ("Library/Caches/Yarn", ["yarn", "cache", "clean"], nil),
            ("Library/Caches/Homebrew", ["brew", "cleanup", "--prune=30"], Owner(name: "Homebrew", pgrep: ["-x", "brew"])),
            (".gradle/caches", [], Owner(name: "Gradle", pgrep: ["-f", "GradleDaemon"])),
            (".gradle/wrapper/dists", [], Owner(name: "Gradle", pgrep: ["-f", "GradleDaemon"])),
            ("Library/Caches/JetBrains", [], Owner(name: "your JetBrains IDE", bundlePrefix: "com.jetbrains")),
        ]
        for (rel, cmd, owner) in tools {
            let path = home.appendingPathComponent(rel).standardizedFileURL.path
            guard let i = out.firstIndex(where: { $0.url.standardizedFileURL.path == path }) else { continue }
            if !cmd.isEmpty { out[i].action = .toolOrRemove(cmd, out[i].url) }
            out[i].owner = owner
        }
        let goMod = home.appendingPathComponent("go/pkg/mod")
        if exists(goMod) {
            add(Candidate(title: "Go module cache", url: goMod, category: .devCaches, safety: .safe, reason: "Downloaded Go modules.",
                          action: .commands([["go", "clean", "-modcache"]]), minBytes: 100 * 1_048_576))
        }
        // Old Node versions under nvm.
        let defaultNode = (try? String(contentsOf: home.appendingPathComponent(".nvm/alias/default"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        for v in children(home.appendingPathComponent(".nvm/versions/node")).filter(isDir) {
            let name = v.lastPathComponent
            let isDefault = !defaultNode.isEmpty && name.hasPrefix(defaultNode.hasPrefix("v") ? defaultNode : "v" + defaultNode)
            add(Candidate(title: "Node \(name) (nvm)", url: v, category: .devCaches, safety: isDefault ? .personal : .review,
                          reason: isDefault ? "Your default Node version." : "Node version installed with nvm. Remove if no project uses it.",
                          action: .remove(v), minBytes: 50 * 1_048_576))
        }
        for t in children(home.appendingPathComponent(".rustup/toolchains")).filter(isDir) {
            add(Candidate(title: "Rust toolchain \(t.lastPathComponent)", url: t, category: .devCaches, safety: .review,
                          reason: "Installed Rust toolchain. Remove old ones with `rustup toolchain uninstall`.",
                          action: .commands([["rustup", "toolchain", "uninstall", t.lastPathComponent]]), minBytes: 200 * 1_048_576))
        }
        // Anything else large in ~/.cache.
        for c in children(home.appendingPathComponent(".cache")).filter(isDir) where !overlapsClaimed(c) {
            add(Candidate(title: "~/.cache/\(c.lastPathComponent)", url: c, category: .devCaches, safety: .review,
                          reason: "Tool cache. Usually safe, but some tools keep downloaded assets here.",
                          action: .remove(c), minBytes: 300 * 1_048_576))
        }
    }

    private func libraryCaches() {
        for c in children(home.appendingPathComponent("Library/Caches")).filter(isDir) {
            let name = c.lastPathComponent
            let owner = name.contains(".") ? Owner(name: appName(forBundleID: name) ?? name, bundlePrefix: name) : nil
            add(Candidate(title: appName(forBundleID: name).map { "\($0) (\(name))" } ?? name, url: c, category: .appCaches, safety: .safe,
                          reason: "App cache. The app rebuilds it. Skipped automatically while the app is running.",
                          lastActive: modified(c), action: .remove(c), owner: owner, minBytes: 300 * 1_048_576))
        }
    }

    // MARK: - Docker

    private func docker() async {
        let r = await Shell.run("docker", ["system", "df", "--format", "{{json .}}"])
        guard r.ok else { return }
        let dockerData = home.appendingPathComponent("Library/Containers/com.docker.docker")
        for line in r.output.split(separator: "\n") {
            guard let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String],
                  let type = d["Type"], let rec = d["Reclaimable"] else { continue }
            let bytes = Self.parseDockerSize(rec)
            guard bytes > 50 * 1_048_576 else { continue }
            let (title, safety, reason, cmd): (String, Safety, String, [String])
            switch type {
            case "Images":
                (title, safety, reason, cmd) = ("Unused Docker images", .safe, "Images not used by any container. Pulled again when needed.", ["docker", "image", "prune", "-a", "-f"])
            case "Build Cache":
                (title, safety, reason, cmd) = ("Docker build cache", .safe, "Layer cache from docker builds.", ["docker", "builder", "prune", "-a", "-f"])
            case "Local Volumes":
                (title, safety, reason, cmd) = ("Unused Docker volumes", .personal, "Volumes not attached to a container. They may hold local database data!", ["docker", "volume", "prune", "-a", "-f"])
            case "Containers":
                (title, safety, reason, cmd) = ("Stopped Docker containers", .review, "Stopped containers and their writable layers.", ["docker", "container", "prune", "-f"])
            default: continue
            }
            out.append(Candidate(title: title, url: dockerData, category: .docker, safety: safety,
                                 reason: reason + " Docker Desktop may need a restart to shrink its disk image.",
                                 action: .commands([cmd]), knownBytes: bytes, minBytes: 0))
        }
    }

    static func parseDockerSize(_ s: String) -> Int64 {
        let token = s.split(separator: " ").first.map(String.init) ?? ""
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("KB", 1e3), ("B", 1)]
        for (u, m) in units where token.hasSuffix(u) {
            return Int64((Double(token.dropLast(u.count)) ?? 0) * m)
        }
        return 0
    }

    // MARK: - Other

    /// Model folders of common local-AI tools. Paths are relative to home.
    private static let modelFolders: [(path: String, title: String, reason: String, removable: Bool)] = [
        (".cache/huggingface", "Hugging Face models", "Models downloaded by transformers, diffusers, MLX and other Hugging Face tools. Re-downloaded when needed, but slowly.", true),
        (".ollama/models", "Ollama models", "Remove single models with `ollama rm <name>`; `ollama list` shows them.", true),
        (".lmstudio/models", "LM Studio models", "Manage them in LM Studio › My Models.", false),
        (".cache/lm-studio/models", "LM Studio models", "Manage them in LM Studio › My Models.", false),
        ("Library/Application Support/Jan/data/models", "Jan models", "Manage them in Jan › Settings › Models.", false),
        ("jan/models", "Jan models", "Manage them in Jan › Settings › Models.", false),
        ("Library/Application Support/nomic.ai/GPT4All", "GPT4All models", "Manage them in GPT4All › Models.", false),
        ("Library/Containers/com.liuliu.draw-things/Data/Documents/Models", "Draw Things models", "Manage them in Draw Things › Model › Manage.", false),
        (".diffusionbee", "DiffusionBee models", "Models and images from DiffusionBee.", false),
        (".cache/torch", "PyTorch model cache", "Models downloaded by PyTorch Hub and torchvision. Re-downloaded when needed.", true),
        (".cache/whisper", "Whisper models", "Speech-to-text models downloaded by Whisper. Re-downloaded when needed.", true),
        ("Library/Caches/llama.cpp", "llama.cpp models", "Models downloaded by llama.cpp with `-hf`. Re-downloaded when needed.", true),
        (".cache/llama.cpp", "llama.cpp models", "Models downloaded by llama.cpp with `-hf`. Re-downloaded when needed.", true),
    ]

    /// Markers inside a `models` folder that identify an image-generation UI (ComfyUI, Automatic1111, Forge, Fooocus…).
    private static let imageUIMarkers = ["checkpoints", "Stable-diffusion", "diffusion_models", "loras", "Lora", "unet"]

    private func aiModels() {
        for m in Self.modelFolders {
            let url = home.appendingPathComponent(m.path)
            guard exists(url) else { continue }
            add(Candidate(title: m.title, url: url, category: .aiModels, safety: .personal, reason: m.reason,
                          action: m.removable ? .remove(url) : .revealOnly, minBytes: 500 * 1_048_576))
        }
        // Image-generation UIs, wherever they were cloned: home, project folders, and Documents (ComfyUI Desktop).
        var bases = [home] + projectRoots
        if Store.checkFullDiskAccess() { bases.append(home.appendingPathComponent("Documents")) }
        var seen = Set<String>()
        for base in bases {
            for dir in children(base).filter(isDir) {
                let models = dir.appendingPathComponent("models")
                guard seen.insert(models.standardizedFileURL.path).inserted,
                      Self.imageUIMarkers.contains(where: { exists(models.appendingPathComponent($0)) }) else { continue }
                add(Candidate(title: "\(dir.lastPathComponent) models", url: models, category: .aiModels, safety: .personal,
                              reason: "Checkpoints, LoRAs and other image-model files. Delete the ones you no longer use from inside the folder.",
                              action: .revealOnly, minBytes: 500 * 1_048_576))
            }
        }
    }

    private static let installerExts: Set<String> = ["dmg", "pkg", "mpkg", "msi", "exe", "xip", "iso", "apk", "ipa"]
    private static let partialExts: Set<String> = ["crdownload", "part", "download", "partial"]

    private func isInstaller(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if Self.installerExts.contains(ext) { return true }
        let name = url.lastPathComponent.lowercased()
        return ext == "zip" && (name.contains("install") || name.contains("setup"))
    }

    /// The later of "modified" and "added to this folder": when the user last touched it.
    private func lastTouched(_ url: URL) -> Date? {
        let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .addedToDirectoryDateKey])
        return [v?.contentModificationDate, v?.addedToDirectoryDate].compactMap { $0 }.max()
    }

    private func downloads() {
        let dir = home.appendingPathComponent("Downloads")
        for item in children(dir) {
            let ext = item.pathExtension.lowercased()
            let touched = lastTouched(item)
            let days = touched?.daysAgo ?? 0
            if Self.partialExts.contains(ext) {
                add(Candidate(title: item.lastPathComponent, url: item, category: .downloads, safety: .safe,
                              reason: "Unfinished download. Skipped if a browser is still writing to it.",
                              lastActive: touched, action: .remove(item), minBytes: 1_048_576))
            } else if isInstaller(item) {
                add(Candidate(title: item.lastPathComponent, url: item, category: .downloads, safety: .safe,
                              reason: "Installer. Usually not needed once the app is installed.",
                              lastActive: touched, action: .remove(item), minBytes: 20 * 1_048_576))
            } else if days >= 90 {
                add(Candidate(title: item.lastPathComponent, url: item, category: .downloads, safety: .review,
                              reason: "In Downloads and untouched for \(days) days.",
                              lastActive: touched, action: .remove(item), minBytes: 50 * 1_048_576))
            } else {
                add(Candidate(title: item.lastPathComponent, url: item, category: .downloads, safety: .review,
                              reason: "Large item in Downloads.",
                              lastActive: touched, action: .remove(item), minBytes: 200 * 1_048_576))
            }
        }
    }

    /// Installers elsewhere: Desktop, iCloud Drive and subfolders of Downloads, plus old macOS installers.
    private func installers() {
        let places = [
            home.appendingPathComponent("Desktop"),
            home.appendingPathComponent("Downloads"),
            home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs"),
            home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Downloads"),
        ]
        for place in places {
            for item in children(place) {
                if isInstaller(item) {
                    add(Candidate(title: item.lastPathComponent, url: item, category: .downloads, safety: .safe,
                                  reason: "Installer. Usually not needed once the app is installed.",
                                  lastActive: lastTouched(item), action: .remove(item), minBytes: 20 * 1_048_576))
                } else if isDir(item) && place.lastPathComponent == "Downloads" {
                    for sub in children(item) where isInstaller(sub) {
                        add(Candidate(title: sub.lastPathComponent, url: sub, category: .downloads, safety: .safe,
                                      reason: "Installer inside \(item.lastPathComponent). Usually not needed once the app is installed.",
                                      lastActive: lastTouched(sub), action: .remove(sub), minBytes: 20 * 1_048_576))
                    }
                }
            }
        }
        let current = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        for app in children(URL(fileURLWithPath: "/Applications")) where app.lastPathComponent.hasPrefix("Install macOS") && app.pathExtension == "app" {
            let version = (Bundle(url: app)?.infoDictionary?["DTPlatformVersion"] as? String) ?? ""
            let isCurrent = version.hasPrefix("\(current)")
            add(Candidate(title: app.deletingPathExtension().lastPathComponent, url: app, category: .downloads,
                          safety: isCurrent ? .review : .safe,
                          reason: "Full macOS installer. Re-download it from the App Store if you ever need it.",
                          lastActive: lastTouched(app), action: .recycle(app), minBytes: 500 * 1_048_576))
        }
    }

    private func logs() {
        let dir = home.appendingPathComponent("Library/Logs")
        for item in children(dir) {
            let name = item.lastPathComponent
            if name == "Ampleroom" { continue }
            let crash = name == "DiagnosticReports"
            add(Candidate(title: crash ? "Crash reports" : name, url: item, category: .logs, safety: crash ? .review : .safe,
                          reason: crash ? "Crash and hang reports. Useful only when reporting a bug." : "Log files. Only useful for troubleshooting this app.",
                          lastActive: modified(item), action: crash ? .removeContents(item) : .remove(item), minBytes: 50 * 1_048_576))
        }
    }

    /// Attachment copies Mail saved when you opened them, older than 30 days.
    private func mailAttachments() {
        let dirs = [
            home.appendingPathComponent("Library/Containers/com.apple.mail/Data/Library/Mail Downloads"),
            home.appendingPathComponent("Library/Mail Downloads"),
        ]
        for dir in dirs where exists(dir) {
            let old = children(dir).filter { (lastTouched($0)?.daysAgo ?? 0) >= 30 }
            guard !old.isEmpty else { continue }
            let bytes = old.reduce(Int64(0)) { $0 + allocatedSize($1) }
            add(Candidate(title: "\(old.count) opened attachment(s) older than 30 days", url: dir, category: .mailAttachments, safety: .safe,
                          reason: "Copies made when you opened attachments in Mail. The originals stay in your email.",
                          action: .removeItems(old), owner: Owner(name: "Mail", bundlePrefix: "com.apple.mail"),
                          knownBytes: bytes, minBytes: 20 * 1_048_576))
        }
    }

    private func allocatedSize(_ url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        if let v = try? url.resourceValues(forKeys: keys), v.isDirectory != true { return Int64(v.totalFileAllocatedSize ?? 0) }
        var total: Int64 = 0
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys)) {
            for case let f as URL in e { total += Int64((try? f.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }

    private func appName(forBundleID id: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return url.deletingPathExtension().lastPathComponent
    }

    /// Never offer a "build" folder that contains files tracked by git: then it is source, not output.
    private func dropGitTracked() async {
        var keep: [Candidate] = []
        for c in out {
            if c.category == .buildOutputs, let root = projectRoots.first(where: { c.url.path.hasPrefix($0.path + "/") }),
               let repo = Guard.gitRoot(containing: c.url, stopAt: root),
               await Guard.hasTrackedFiles(c.url, repo: repo) {
                continue
            }
            keep.append(c)
        }
        out = keep
    }

    private func appData() {
        for app in children(home.appendingPathComponent("Library/Application Support")).filter(isDir) {
            add(Candidate(title: app.lastPathComponent, url: app, category: .appData, safety: .personal,
                          reason: "Application data. Clean it from inside the app, or uninstall the app if you no longer use it.",
                          lastActive: modified(app), action: .revealOnly, minBytes: 1024 * 1_048_576))
        }
        let backups = home.appendingPathComponent("Library/Application Support/MobileSync/Backup")
        if exists(backups) {
            add(Candidate(title: "iPhone/iPad backups", url: backups, category: .appData, safety: .personal,
                          reason: "Local device backups. Manage them in Finder › your device › Manage Backups.",
                          action: .revealOnly, minBytes: 500 * 1_048_576))
        }
    }

    private func trash() {
        let t = home.appendingPathComponent(".Trash")
        add(Candidate(title: "Trash", url: t, category: .trash, safety: .safe,
                      reason: "Files you already deleted. Emptying the Trash frees their space.",
                      action: .removeContents(t), minBytes: 10 * 1_048_576))
    }
}
