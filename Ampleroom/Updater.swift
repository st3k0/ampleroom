import SwiftUI
import Sparkle

/// Sparkle auto-update. Only official builds turn it on: scripts/release.sh builds with
/// AMPLEROOM_UPDATES=YES, which sets `AmpleroomUpdates` in Info.plist. Copies built from
/// source keep it off, so they never offer the official build as an update.
@Observable @MainActor
final class Updater {
    static let isOfficialBuild: Bool = {
        let flag = Bundle.main.object(forInfoDictionaryKey: "AmpleroomUpdates") as? String
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        return flag == "YES" && !key.isEmpty
    }()

    @ObservationIgnored private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    private(set) var canCheckForUpdates = false

    var automaticallyChecks: Bool {
        get { access(keyPath: \.automaticallyChecks); return controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            withMutation(keyPath: \.automaticallyChecks) { controller?.updater.automaticallyChecksForUpdates = newValue }
        }
    }

    var lastChecked: Date? { controller?.updater.lastUpdateCheckDate }

    init() {
        guard Self.isOfficialBuild else { controller = nil; return }
        let c = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        controller = c
        observation = c.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] u, _ in
            let value = u.canCheckForUpdates
            Task { @MainActor in self?.canCheckForUpdates = value }
        }
    }

    var isEnabled: Bool { controller != nil }

    func checkForUpdates() { controller?.checkForUpdates(nil) }
}

/// "Check for Updates…" for the app menu and the menu bar window.
struct CheckForUpdatesButton: View {
    let updater: Updater
    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}
