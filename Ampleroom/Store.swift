import SwiftUI
import UserNotifications
import ServiceManagement

@MainActor
@Observable
final class Store {
    var volume = VolumeInfo.current()
    var findings: [Finding] = []
    var isScanning = false
    var status = ""
    var sized = 0
    var toSize = 0
    var lastScan: Date?
    var isCleaning = false
    var cleanLog: [String] = []
    var history: [HistoryEntry] = HistoryLog.load()
    var apps: [InstalledApp] = []
    var appsLoading = false
    var ignored: Set<String> {
        didSet { UserDefaults.standard.set(Array(ignored), forKey: "ignoredPaths") }
    }
    var projectRoots: [URL] {
        didSet { UserDefaults.standard.set(projectRoots.map(\.path), forKey: "projectRoots") }
    }

    // MARK: Setup
    var userMode: UserMode {
        didSet {
            UserDefaults.standard.set(userMode.rawValue, forKey: "userMode")
            if oldValue != userMode && hasOnboarded { scan() }
        }
    }
    var hasOnboarded: Bool {
        didSet { UserDefaults.standard.set(hasOnboarded, forKey: "hasOnboarded") }
    }

    /// A guess for the first-run question: developer tools or their caches exist on this Mac.
    nonisolated static func looksLikeDeveloper() -> Bool {
        let home = NSHomeDirectory()
        let signs = [".gitconfig", "Library/Developer/Xcode", ".npm", ".cargo", ".gradle", ".docker", ".pyenv", ".nvm", ".bun", "go/pkg"]
        return signs.contains { FileManager.default.fileExists(atPath: home + "/" + $0) }
    }

    // MARK: Permissions & monitoring state
    var hasFullDiskAccess = Store.checkFullDiskAccess()
    var showInMenuBar: Bool {
        didSet { UserDefaults.standard.set(showInMenuBar, forKey: "showInMenuBar") }
    }
    var notifyLowSpace: Bool {
        didSet {
            UserDefaults.standard.set(notifyLowSpace, forKey: "notifyLowSpace")
            if notifyLowSpace { requestNotificationPermission() }
        }
    }
    var lowSpaceThresholdGB: Int {
        didSet {
            UserDefaults.standard.set(lowSpaceThresholdGB, forKey: "lowSpaceThresholdGB")
            lowSpaceWarned = false
            checkLowSpace()
        }
    }
    var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled
    var launchAtLoginError: String?
    @ObservationIgnored private var lowSpaceWarned = false
    @ObservationIgnored private var monitorTask: Task<Void, Never>?

    var isLowOnSpace: Bool { volume.available < Int64(lowSpaceThresholdGB) * 1_000_000_000 }

    init() {
        if let saved = UserDefaults.standard.stringArray(forKey: "projectRoots") {
            projectRoots = saved.map { URL(fileURLWithPath: $0) }
        } else {
            let home = URL(fileURLWithPath: NSHomeDirectory())
            projectRoots = Scanner.defaultProjectRootNames
                .map { home.appendingPathComponent($0) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        let d = UserDefaults.standard
        ignored = Set(d.stringArray(forKey: "ignoredPaths") ?? [])
        hasOnboarded = DemoData.isOn || d.bool(forKey: "hasOnboarded")
        userMode = DemoData.isOn ? .developer : d.string(forKey: "userMode").flatMap(UserMode.init) ?? (Store.looksLikeDeveloper() ? .developer : .everyday)
        d.register(defaults: ["showInMenuBar": true, "notifyLowSpace": true, "lowSpaceThresholdGB": 20])
        showInMenuBar = d.bool(forKey: "showInMenuBar")
        notifyLowSpace = d.bool(forKey: "notifyLowSpace")
        lowSpaceThresholdGB = d.integer(forKey: "lowSpaceThresholdGB")
        if DemoData.isOn {
            // Sample data for screenshots: nothing is scanned, cleaned or saved.
            history = DemoData.history
            loadDemo()
            return
        }
        if notifyLowSpace { requestNotificationPermission() }
        startMonitoring()
    }

    private func loadDemo() {
        volume = DemoData.volume
        hasFullDiskAccess = true
        findings = DemoData.findings.sorted { $0.bytes > $1.bytes }
        lastScan = Date().addingTimeInterval(-120)
    }

    // MARK: Monitoring

    /// Refreshes free space every minute and warns once when it drops below the threshold.
    func startMonitoring() {
        guard monitorTask == nil else { return }
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshVolume()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func refreshVolume() {
        if DemoData.isOn { return }
        volume = VolumeInfo.current()
        hasFullDiskAccess = Self.checkFullDiskAccess()
        checkLowSpace()
    }

    private func checkLowSpace() {
        let threshold = Int64(lowSpaceThresholdGB) * 1_000_000_000
        if volume.available < threshold {
            if !lowSpaceWarned && notifyLowSpace {
                lowSpaceWarned = true
                sendLowSpaceNotification()
            }
        } else if volume.available > threshold + 2_000_000_000 {
            lowSpaceWarned = false   // re-arm once there is comfortable headroom again
        }
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func sendLowSpaceNotification() {
        let content = UNMutableNotificationContent()
        content.title = "Your disk is almost full"
        content.body = "Only \(volume.available.bytesString) free. Open Ampleroom to see what you can safely clean."
        content.sound = .default
        let req = UNNotificationRequest(identifier: "low-space", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: Full Disk Access

    /// The TCC database is only readable when the app has Full Disk Access.
    nonisolated static func checkFullDiskAccess() -> Bool {
        let probes = [
            NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db",
            NSHomeDirectory() + "/Library/Safari/Bookmarks.plist",
        ]
        for p in probes {
            if let h = FileHandle(forReadingAtPath: p) {
                try? h.close()
                return true
            }
        }
        return false
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Queries

    func findings(in category: Category) -> [Finding] {
        findings.filter { $0.category == category }.sorted { $0.bytes > $1.bytes }
    }

    func total(_ category: Category? = nil, safety: Safety? = nil) -> Int64 {
        findings.filter {
            (category == nil || $0.category == category) && (safety == nil || $0.safety == safety) && $0.action.isCleanable
        }.reduce(0) { $0 + $1.bytes }
    }

    var activeCategories: [Category] {
        Category.allCases.filter { c in findings.contains { $0.category == c } }
    }

    var topFindings: [Finding] {
        findings.filter { $0.action.isCleanable }.sorted { $0.bytes > $1.bytes }.prefix(10).map { $0 }
    }

    // MARK: Scan

    func scan() {
        guard !isScanning else { return }
        if DemoData.isOn { loadDemo(); return }
        isScanning = true
        findings = []
        sized = 0
        toSize = 0
        volume = VolumeInfo.current()
        let roots = projectRoots
        let ignoredPaths = ignored
        let developer = userMode == .developer
        Task {
            let candidates = await Task.detached(priority: .userInitiated) {
                await Scanner(projectRoots: roots, developer: developer).run { msg in
                    Task { @MainActor in self.status = msg }
                }
            }.value
            let visible = candidates.filter { !ignoredPaths.contains($0.url.path) }
            status = "Measuring \(visible.count) items…"
            toSize = visible.count
            await measure(visible)
            status = ""
            isScanning = false
            lastScan = Date()
            refreshVolume()
        }
    }

    /// Sizes candidates in parallel (bounded) and publishes findings as they arrive.
    private func measure(_ candidates: [Candidate]) async {
        await withTaskGroup(of: Finding?.self) { group in
            var iterator = candidates.makeIterator()
            func addNext() -> Bool {
                guard let c = iterator.next() else { return false }
                group.addTask {
                    let bytes: Int64
                    if let known = c.knownBytes { bytes = known } else { bytes = await Shell.diskUsage(c.url) }
                    guard bytes >= c.minBytes, bytes > 0 else { return nil }
                    return Finding(title: c.title, url: c.url, bytes: bytes, category: c.category, safety: c.safety,
                                   reason: c.reason, project: c.project, lastActive: c.lastActive, action: c.action,
                                   owner: c.owner, identity: FileIdentity.of(c.url))
                }
                return true
            }
            for _ in 0..<8 { if !addNext() { break } }
            for await result in group {
                sized += 1
                if let f = result { findings.append(f) }
                _ = addNext()
            }
        }
    }

    // MARK: Clean

    func clean(_ items: [Finding], toTrash: Bool) async {
        if DemoData.isOn { return }
        isCleaning = true
        cleanLog = []
        let before = VolumeInfo.current().available
        var entries: [HistoryEntry] = []
        for item in items where item.action.isCleanable {
            status = "Cleaning \(item.title)…"
            let outcome = await Cleaner.perform(item, toTrash: toTrash)
            let title = [item.project, item.title].compactMap { $0 }.joined(separator: " › ")
            if let error = outcome.error {
                cleanLog.append("✗ \(title): \(error)")
            } else {
                cleanLog.append("✓ \(title) (\(item.bytes.bytesString))")
                findings.removeAll { $0.id == item.id }
            }
            entries.append(HistoryEntry(date: Date(), title: title, path: item.path, bytes: item.bytes,
                                        method: outcome.method, success: outcome.error == nil, message: outcome.error))
        }
        record(entries)
        refreshVolume()
        let freed = volume.available - before
        cleanLog.append(freed > 0 ? "Freed \(freed.bytesString) of disk space." : "Done.")
        if toTrash { cleanLog.append("Items were moved to the Trash. Empty it to actually free the space.") }
        status = ""
        isCleaning = false
    }

    func record(_ entries: [HistoryEntry]) {
        HistoryLog.append(entries)
        history.insert(contentsOf: entries.reversed(), at: 0)
    }

    // MARK: Ignore list

    func ignore(_ f: Finding) {
        guard let path = f.url?.path else { return }
        ignored.insert(path)
        findings.removeAll { $0.url?.path == path }
    }

    func unignore(_ path: String) {
        ignored.remove(path)
    }

    // MARK: Applications

    func loadApps() {
        guard !appsLoading else { return }
        appsLoading = true
        Task {
            let list = await Task.detached(priority: .userInitiated) { AppsScanner.installedApps() }.value
            apps = list
            await withTaskGroup(of: (String, Int64).self) { group in
                var it = list.makeIterator()
                for _ in 0..<6 { if let a = it.next() { group.addTask { (a.id, await Shell.diskUsage(a.url)) } } }
                for await (id, bytes) in group {
                    if let i = apps.firstIndex(where: { $0.id == id }) { apps[i].bytes = bytes }
                    if let a = it.next() { group.addTask { (a.id, await Shell.diskUsage(a.url)) } }
                }
            }
            appsLoading = false
        }
    }

    /// Moves the app and the chosen leftovers to the Trash. Returns an error message, or nil.
    func uninstall(_ app: InstalledApp, leftovers: [Leftover]) async -> String? {
        if NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).contains(where: { !$0.isTerminated }) {
            return "\(app.name) is running. Quit it first."
        }
        guard Cleaner.isAllowed(app.url, recycle: true) else { return "Refused: \(app.url.path) is not in an Applications folder." }
        let extra = leftovers.map(\.url).filter { Cleaner.isAllowed($0) }
        let error = await Cleaner.recycle([app.url] + extra)
        let total = (app.bytes ?? 0) + leftovers.reduce(0) { $0 + $1.bytes }
        record([HistoryEntry(date: Date(), title: "Uninstalled \(app.name)" + (extra.isEmpty ? "" : " + \(extra.count) leftover(s)"),
                             path: app.url.path, bytes: total, method: "Uninstalled", success: error == nil, message: error)])
        if error == nil {
            apps.removeAll { $0.id == app.id }
            refreshVolume()
        }
        return error
    }

    func reveal(_ f: Finding) {
        guard let url = f.url else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
