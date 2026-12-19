import Foundation

/// Sample data for screenshots and demos. Start the app with `-AmpleroomDemo YES`:
///
///     open -n Ampleroom.app --args -AmpleroomDemo YES
///
/// Demo mode shows these findings instead of scanning, never cleans anything and saves no settings,
/// so screenshots show no real files. Project names and sizes are made up.
enum DemoData {
    static let isOn = UserDefaults.standard.bool(forKey: "AmpleroomDemo")

    private static let home = URL(fileURLWithPath: NSHomeDirectory())
    private static func u(_ path: String) -> URL { home.appendingPathComponent(path) }
    private static func gb(_ v: Double) -> Int64 { Int64(v * 1_000_000_000) }
    private static func mb(_ v: Double) -> Int64 { Int64(v * 1_000_000) }
    private static func ago(_ days: Int) -> Date { Date().addingTimeInterval(-Double(days) * 86_400) }

    static let volume = VolumeInfo(total: 494_384_795_648, available: gb(41.7), importantAvailable: gb(58.2))

    static var findings: [Finding] {
        [
            // Dependencies
            Finding(title: "node_modules", url: u("Projects/atlas-web/node_modules"), bytes: gb(1.84), category: .dependencies, safety: .safe,
                    reason: "Installed dependencies of a project inactive for 96 days. Restore with `npm/yarn/bun install`.",
                    project: "atlas-web", lastActive: ago(96), action: .remove(u("Projects/atlas-web/node_modules"))),
            Finding(title: "node_modules", url: u("Projects/pixel-board/node_modules"), bytes: gb(1.12), category: .dependencies, safety: .safe,
                    reason: "Installed dependencies of a project inactive for 211 days. Restore with `npm/yarn/bun install`.",
                    project: "pixel-board", lastActive: ago(211), action: .remove(u("Projects/pixel-board/node_modules"))),
            Finding(title: "node_modules", url: u("Projects/notes-api/node_modules"), bytes: mb(684), category: .dependencies, safety: .review,
                    reason: "Installed dependencies. You worked on this project 3d ago; you'd need to run `npm/yarn/bun install` again.",
                    project: "notes-api", lastActive: ago(3), action: .remove(u("Projects/notes-api/node_modules"))),
            Finding(title: "Pods", url: u("Projects/orbit-ios/Pods"), bytes: mb(912), category: .dependencies, safety: .safe,
                    reason: "Installed dependencies of a project inactive for 58 days. Restore with `pod install`.",
                    project: "orbit-ios", lastActive: ago(58), action: .remove(u("Projects/orbit-ios/Pods"))),
            Finding(title: ".venv", url: u("Projects/weather-ml/.venv"), bytes: gb(2.31), category: .dependencies, safety: .safe,
                    reason: "Installed dependencies of a project inactive for 140 days. Restore with `pip install`.",
                    project: "weather-ml", lastActive: ago(140), action: .remove(u("Projects/weather-ml/.venv"))),

            // Build outputs
            Finding(title: "target", url: u("Projects/fastgrep/target"), bytes: gb(6.42), category: .buildOutputs, safety: .safe,
                    reason: "Rust build output. Rebuilt by the next `cargo build` (first build will be slow). Project inactive for 74 days.",
                    project: "fastgrep", lastActive: ago(74), action: .remove(u("Projects/fastgrep/target"))),
            Finding(title: ".next", url: u("Projects/atlas-web/.next"), bytes: mb(845), category: .buildOutputs, safety: .safe,
                    reason: "JavaScript framework build cache. Project inactive for 96 days.",
                    project: "atlas-web", lastActive: ago(96), action: .remove(u("Projects/atlas-web/.next"))),
            Finding(title: "build", url: u("Projects/orbit-android/app/build"), bytes: gb(1.37), category: .buildOutputs, safety: .safe,
                    reason: "Gradle/Android build output. Rebuilt on the next build. Project inactive for 33 days.",
                    project: "orbit-android", lastActive: ago(33), action: .remove(u("Projects/orbit-android/app/build"))),

            // Xcode
            Finding(title: "DerivedData", url: u("Library/Developer/Xcode/DerivedData"), bytes: gb(18.6), category: .xcode, safety: .safe,
                    reason: "Build intermediates for all Xcode projects. Rebuilt automatically.",
                    lastActive: ago(1), action: .removeContents(u("Library/Developer/Xcode/DerivedData"))),
            Finding(title: "Simulator devices", url: u("Library/Developer/CoreSimulator/Devices"), bytes: gb(14.2), category: .xcode, safety: .review,
                    reason: "Apps and data installed on every simulator. Erasing keeps the devices but resets them, and removes devices whose runtime is gone.",
                    lastActive: ago(6), action: .commands([["xcrun", "simctl", "erase", "all"]])),
            Finding(title: "Archives", url: u("Library/Developer/Xcode/Archives"), bytes: gb(4.9), category: .xcode, safety: .review,
                    reason: "Archived app builds. Keep the ones for released versions if you need to symbolicate crash reports.",
                    lastActive: ago(45), action: .removeContents(u("Library/Developer/Xcode/Archives"))),

            // Developer caches
            Finding(title: "Gradle caches", url: u(".gradle/caches"), bytes: gb(7.8), category: .devCaches, safety: .safe,
                    reason: "Downloaded dependencies and build cache. Re-downloaded on the next build.",
                    action: .removeContents(u(".gradle/caches"))),
            Finding(title: "npm cache", url: u(".npm/_cacache"), bytes: gb(3.1), category: .devCaches, safety: .safe,
                    reason: "Tool cache. Usually safe, but some tools keep downloaded assets here.",
                    action: .toolOrRemove(["npm", "cache", "clean", "--force"], u(".npm/_cacache"))),
            Finding(title: "Playwright browsers", url: u("Library/Caches/ms-playwright"), bytes: gb(1.6), category: .devCaches, safety: .safe,
                    reason: "Browsers downloaded by Playwright. Re-installed with `npx playwright install`.",
                    action: .removeContents(u("Library/Caches/ms-playwright"))),

            // Docker
            Finding(title: "Unused Docker images", url: nil, bytes: gb(11.4), category: .docker, safety: .safe,
                    reason: "Images not used by any container. Pulled again when needed. Docker Desktop may need a restart to shrink its disk image.",
                    action: .commands([["docker", "image", "prune", "-a", "-f"]])),
            Finding(title: "Docker build cache", url: nil, bytes: gb(5.2), category: .docker, safety: .safe,
                    reason: "Layer cache from docker builds. Docker Desktop may need a restart to shrink its disk image.",
                    action: .commands([["docker", "builder", "prune", "-a", "-f"]])),

            // Git worktrees
            Finding(title: "fix/login-redirect", url: u("Projects/atlas-web/.claude/worktrees/brave-otter"), bytes: mb(1240), category: .worktrees, safety: .review,
                    reason: "Git worktree of atlas-web on branch `fix/login-redirect`. Created by Claude Code. Make sure its branch is merged or pushed. Removed with `git worktree remove`, which refuses if it has uncommitted changes.",
                    project: "atlas-web", lastActive: ago(19), action: .commands([["git", "-C", u("Projects/atlas-web").path, "worktree", "remove", u("Projects/atlas-web/.claude/worktrees/brave-otter").path]])),
            Finding(title: "feature/offline-sync", url: u("Projects/notes-api/.cursor/worktrees/offline-sync"), bytes: mb(730), category: .worktrees, safety: .review,
                    reason: "Git worktree of notes-api on branch `feature/offline-sync`. Created by Cursor. Make sure its branch is merged or pushed. Removed with `git worktree remove`, which refuses if it has uncommitted changes.",
                    project: "notes-api", lastActive: ago(27), action: .commands([["git", "-C", u("Projects/notes-api").path, "worktree", "remove", u("Projects/notes-api/.cursor/worktrees/offline-sync").path]])),

            // AI models
            Finding(title: "Hugging Face models", url: u(".cache/huggingface"), bytes: gb(23.5), category: .aiModels, safety: .personal,
                    reason: "Models downloaded by transformers, diffusers, MLX and other Hugging Face tools. Re-downloaded when needed, but slowly.",
                    lastActive: ago(12), action: .removeContents(u(".cache/huggingface"))),
            Finding(title: "Ollama models", url: u(".ollama/models"), bytes: gb(9.1), category: .aiModels, safety: .personal,
                    reason: "Remove single models with `ollama rm <name>`; `ollama list` shows them.",
                    lastActive: ago(40), action: .revealOnly),

            // Everyday
            Finding(title: "Google Chrome", url: u("Library/Caches/Google/Chrome"), bytes: gb(1.9), category: .appCaches, safety: .safe,
                    reason: "App cache. The app rebuilds it. Skipped automatically while the app is running.",
                    action: .removeContents(u("Library/Caches/Google/Chrome"))),
            Finding(title: "Spotify", url: u("Library/Caches/com.spotify.client"), bytes: gb(2.7), category: .appCaches, safety: .safe,
                    reason: "App cache. The app rebuilds it. Skipped automatically while the app is running.",
                    action: .removeContents(u("Library/Caches/com.spotify.client"))),
            Finding(title: "Slack", url: u("Library/Caches/com.tinyspeck.slackmacgap"), bytes: mb(780), category: .appCaches, safety: .safe,
                    reason: "App cache. The app rebuilds it. Skipped automatically while the app is running.",
                    action: .removeContents(u("Library/Caches/com.tinyspeck.slackmacgap"))),
            Finding(title: "Install macOS Sequoia.app", url: URL(fileURLWithPath: "/Applications/Install macOS Sequoia.app"), bytes: gb(14.9), category: .downloads, safety: .review,
                    reason: "Full macOS installer. Re-download it from the App Store if you ever need it.",
                    lastActive: ago(160), action: .recycle(URL(fileURLWithPath: "/Applications/Install macOS Sequoia.app"))),
            Finding(title: "Figma-124.5.dmg", url: u("Downloads/Figma-124.5.dmg"), bytes: mb(412), category: .downloads, safety: .review,
                    reason: "Installer. Usually not needed once the app is installed.",
                    lastActive: ago(64), action: .remove(u("Downloads/Figma-124.5.dmg"))),
            Finding(title: "trip-video-4k.mov", url: u("Downloads/trip-video-4k.mov"), bytes: gb(3.4), category: .downloads, safety: .personal,
                    reason: "In Downloads and untouched for 182 days.",
                    lastActive: ago(182), action: .remove(u("Downloads/trip-video-4k.mov"))),
            Finding(title: "Mail Downloads", url: u("Library/Containers/com.apple.mail/Data/Library/Mail Downloads"), bytes: gb(1.3), category: .mailAttachments, safety: .safe,
                    reason: "Copies made when you opened attachments in Mail. The originals stay in your email.",
                    action: .removeContents(u("Library/Containers/com.apple.mail/Data/Library/Mail Downloads"))),
            Finding(title: "Adobe Creative Cloud", url: u("Library/Application Support/Adobe"), bytes: gb(2.2), category: .leftovers, safety: .review,
                    reason: "Data left behind by an app that is no longer installed.",
                    lastActive: ago(300), action: .recycle(u("Library/Application Support/Adobe"))),
            Finding(title: "Logs", url: u("Library/Logs"), bytes: mb(640), category: .logs, safety: .safe,
                    reason: "Log files. Only useful for troubleshooting this app.",
                    action: .removeContents(u("Library/Logs"))),
            Finding(title: "Trash", url: u(".Trash"), bytes: gb(4.6), category: .trash, safety: .safe,
                    reason: "Files you already deleted. Emptying the Trash frees their space.",
                    action: .removeContents(u(".Trash"))),
        ]
    }

    static var history: [HistoryEntry] {
        [
            HistoryEntry(date: ago(2), title: "Xcode & Simulators › DerivedData", path: "~/Library/Developer/Xcode/DerivedData", bytes: gb(12.4), method: "Deleted", success: true),
            HistoryEntry(date: ago(2), title: "Docker build cache", path: "", bytes: gb(3.8), method: "Command", success: true),
            HistoryEntry(date: ago(9), title: "pixel-board › node_modules", path: "~/Projects/pixel-board/node_modules", bytes: gb(1.1), method: "Moved to Trash", success: true),
            HistoryEntry(date: ago(9), title: "Zoom", path: "/Applications/zoom.us.app", bytes: mb(520), method: "Uninstalled", success: true),
        ]
    }
}
