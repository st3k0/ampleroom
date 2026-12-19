# Ampleroom

**[Website](https://st3k0.github.io/ampleroom/)** · **[Download](https://github.com/st3k0/ampleroom/releases/latest/download/Ampleroom.dmg)** · [Releases](https://github.com/st3k0/ampleroom/releases)

![Ampleroom's Overview, with sample data](docs/screenshots/overview.png)

A native macOS app that shows what fills your disk and what is safe to remove: caches, old downloads and installers, unused apps and their leftovers, logs, Mail attachments, and, for developers, build folders, dependencies, Xcode and Android data, Docker and git worktrees.

Every suggestion is marked **Safe**, **Review** or **Personal** and explains why. Nothing is removed without confirmation. Items go to the Trash where possible, and Ampleroom skips anything that a running app is using, that is a symlink, that changed since the scan, or that git tracks.

Requires macOS 15 or later.

## Get Ampleroom

There are two ways, with the same features:

- **Download the official app.** It's signed and notarized by Apple, installs from a DMG, and updates itself. Buying it pays for development.
- **Build it yourself from this repository, for free.** Everything is included. Builds from source don't update themselves: pull and build again for new versions.

## Privacy

Ampleroom scans and cleans on your Mac. It doesn't collect analytics and doesn't send file names, paths or scan results anywhere. The only network request the official app makes is to check the update feed (`SUFeedURL` in `project.yml`) for new versions, which you can turn off in Settings. Builds from source make no network requests.

## Build

```sh
brew install xcodegen
xcodegen generate
open Ampleroom.xcodeproj
```

Debug builds sign automatically with the team in `project.yml`. To build without that team, set `DEVELOPMENT_TEAM` to your own, or choose *Sign to Run Locally* in Xcode under Signing & Capabilities.

To see the app with sample data instead of your own files, for screenshots or demos, start it with `-AmpleroomDemo YES` (for example `open -n Ampleroom.app --args -AmpleroomDemo YES`). Demo mode doesn't scan, clean or save settings. The landing page screenshots in `docs/screenshots` are made this way.

Ampleroom needs Full Disk Access for complete results: System Settings › Privacy & Security › Full Disk Access. Each differently signed build counts as a separate app there.

## Contributing

Issues and pull requests are welcome. By contributing, you agree that your contribution is licensed under the GPL-3.0, like the rest of the code.

## License

Ampleroom is free software: you can redistribute it and modify it under the terms of the [GNU General Public License v3.0](LICENSE).

The Ampleroom name and icon are not covered by the license. If you distribute your own build, give it a different name and icon. See [TRADEMARKS.md](TRADEMARKS.md).

© 2026 Bitefolio LLC

---

## Releasing (maintainers)

Ampleroom is distributed outside the Mac App Store as a notarized DMG. It needs Full Disk Access and runs tools like `du`, `lsof` and `git`, so it can't be sandboxed.

### One-time setup

1. **Developer ID signing.** Xcode signed in to the team (Xcode › Settings › Accounts) with an account that has the **Cloud Managed Developer ID** permission. Xcode then signs with Apple's cloud-managed Developer ID certificate, so no local certificate is needed. If a local Developer ID Application certificate exists, the DMG is signed with it too.
2. **Notarization.** The `asc` CLI signed in with an App Store Connect API key (`asc auth status`).
3. **Update signing key.** Sparkle checks every update against an EdDSA key. The private key is in the login keychain under the account `ampleroom`, and its public key is `SPARKLE_PUBLIC_KEY` in `project.yml`. Back up the private key somewhere safe, such as a password manager: if it's lost, existing installs can't verify new updates. Never commit it.

   ```sh
   # Sparkle's tools are downloaded with the package by the first build or release.
   BIN=build/SourcePackages/artifacts/sparkle/Sparkle/bin
   $BIN/generate_keys --account ampleroom -x ampleroom-sparkle.key   # export a backup
   $BIN/generate_keys --account ampleroom -f ampleroom-sparkle.key   # import it on another Mac
   ```

4. **Update feed.** The feed is `docs/appcast.xml`, served by GitHub Pages (repo Settings › Pages › deploy from branch `main`, folder `/docs`) at `SPARKLE_FEED_URL` in `project.yml`. DMGs are attached to GitHub Releases. To host them elsewhere, set `DOWNLOAD_PREFIX` when running the release script.

### Each release

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`.
2. Optionally write release notes in `release-notes/<version>.md`. They're shown in the update window.
3. Run `scripts/release.sh`. It archives with auto-update turned on, signs with Developer ID, notarizes and staples the app, builds a DMG, notarizes and staples the DMG, then adds a signed entry for the new version to `docs/appcast.xml`. Output: `build/release/Ampleroom-<version>.dmg` and its SHA-256 checksum.
4. Publish in this order: create the GitHub release with the DMG, then commit and push `docs/appcast.xml`. The script prints both commands.

Only builds made by the release script check for updates (`AMPLEROOM_UPDATES=YES`). Builds from source have no update feed turned on, so they never replace themselves with the official app.
