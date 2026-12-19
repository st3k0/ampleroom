import SwiftUI
import Combine

/// First-run setup: who the app is for, then Full Disk Access, then the first scan.
struct OnboardingView: View {
    @Environment(Store.self) private var store
    /// Saved so that "Quit & Reopen" after granting Full Disk Access comes back to the same step.
    @AppStorage("onboardingStep") private var step = 0
    @State private var mode: UserMode = .everyday
    private let poll = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case 0: welcome
                case 1: access
                default: ready
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(32)

            Divider()
            HStack {
                StepDots(count: 3, current: step)
                Spacer()
                if step > 0 {
                    Button("Back") { step -= 1 }
                }
                primaryButton
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .frame(width: 600, height: 540)
        .onAppear { mode = store.userMode }
        .onReceive(poll) { _ in if step == 1 { store.refreshVolume() } }
    }

    @ViewBuilder private var primaryButton: some View {
        switch step {
        case 0:
            Button("Continue") {
                store.userMode = mode
                step = store.hasFullDiskAccess ? 2 : 1
            }
            .keyboardShortcut(.defaultAction)
        case 1:
            Button(store.hasFullDiskAccess ? "Continue" : "Skip for Now") { step = 2 }
                .keyboardShortcut(.defaultAction)
        default:
            Button("Start Scan") {
                step = 0
                store.hasOnboarded = true
                store.scan()
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 20) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 72, height: 72)
            VStack(spacing: 6) {
                Text("Welcome to Ampleroom").font(.largeTitle.bold())
                Text("Ampleroom finds what fills your disk and tells you what is safe to remove. Nothing is deleted without your OK.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            Text("Do you write code on this Mac?").font(.headline).padding(.top, 8)
            HStack(spacing: 14) {
                ModeCard(mode: .everyday, selected: $mode, title: "No",
                         detail: "Show apps, downloads, caches, Mail attachments, logs and the Trash.",
                         icon: "person")
                ModeCard(mode: .developer, selected: $mode, title: "Yes",
                         detail: "Also show build folders, dependencies, Xcode, Android, Docker and git worktrees.",
                         icon: "chevron.left.forwardslash.chevron.right")
            }
            Text(Store.looksLikeDeveloper()
                 ? "Developer tools were found on this Mac, so “Yes” is suggested. You can change this later in Settings."
                 : "You can change this later in Settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var access: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: store.hasFullDiskAccess ? "checkmark.shield.fill" : "lock.shield")
                    .font(.system(size: 40))
                    .foregroundStyle(store.hasFullDiskAccess ? .green : .accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Allow Full Disk Access").font(.title.bold())
                    Text(store.hasFullDiskAccess ? "Done. Ampleroom can see the whole disk." : "Recommended, so the scan can see everything.")
                        .foregroundStyle(.secondary)
                }
            }
            Text("macOS hides some folders, such as Mail and app containers, from apps unless you allow it. Without access, Ampleroom still works but misses those places.")
            VStack(alignment: .leading, spacing: 10) {
                Label("Click **Open System Settings** below.", systemImage: "1.circle")
                Label("Turn on the switch next to **Ampleroom**. If it isn’t listed, click **+** and choose Ampleroom from Applications.", systemImage: "2.circle")
                Label("If macOS asks, choose **Quit & Reopen**. Ampleroom comes back to this step.", systemImage: "3.circle")
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Button("Open System Settings") { store.openFullDiskAccessSettings() }
                    .disabled(store.hasFullDiskAccess)
                Spacer()
            }
            Text("Ampleroom never sends anything off your Mac. It only reads file sizes and dates, and changes files only when you click Clean or Uninstall.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var ready: some View {
        VStack(spacing: 18) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: 52))
                .foregroundStyle(.tint)
            Text("Ready to scan").font(.largeTitle.bold())
            VStack(alignment: .leading, spacing: 12) {
                Label("Each item is marked **Safe**, **Review** or **Personal**, with the reason why.", systemImage: "checkmark.seal")
                Label("Cleaning moves items to the Trash when it can, so you can undo it.", systemImage: "trash")
                Label("Items an app is still using are skipped automatically.", systemImage: "hand.raised")
                Label("Free space shows in the menu bar, and you get a warning when it runs low.", systemImage: "menubar.rectangle")
            }
            .padding(.top, 6)
            Text(store.userMode == .developer ? "Set up for developers." : "Set up for everyday use.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
        }
    }
}

private struct ModeCard: View {
    let mode: UserMode
    @Binding var selected: UserMode
    let title: String
    let detail: String
    let icon: String

    var body: some View {
        let on = selected == mode
        Button { selected = mode } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon).font(.title2)
                    Spacer()
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(on ? Color.accentColor : .secondary)
                }
                Text(title).font(.title3.bold())
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(width: 230, height: 140, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12).fill(on ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: on ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

private struct StepDots: View {
    let count: Int
    let current: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Circle()
                    .fill(i == current ? Color.accentColor : Color.secondary.opacity(0.3))
                    .frame(width: 7, height: 7)
            }
        }
    }
}
