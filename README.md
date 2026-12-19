# Ampleroom

A native macOS app that shows what fills your disk and what is safe to remove: caches, old downloads and installers, unused apps and their leftovers, logs, Mail attachments, and, for developers, build folders, dependencies, Xcode and Android data, Docker and git worktrees.

Every suggestion is marked **Safe**, **Review** or **Personal** and explains why. Nothing is removed without confirmation. Items go to the Trash where possible, and Ampleroom skips anything that a running app is using, that is a symlink, that changed since the scan, or that git tracks.

Requires macOS 15 or later.

## Build

```sh
brew install xcodegen
xcodegen generate
open Ampleroom.xcodeproj
```

Debug builds sign automatically with the team in `project.yml`.

## Release

Ampleroom is distributed outside the Mac App Store as a notarized DMG. It needs Full Disk Access and runs tools like `du`, `lsof` and `git`, so it can't be sandboxed.

One-time setup:

1. Xcode signed in to the team (Xcode › Settings › Accounts) with an account that has the **Cloud Managed Developer ID** permission. Xcode then signs with Apple's cloud-managed Developer ID certificate, so no local certificate is needed. If a local Developer ID Application certificate exists, the DMG is signed with it too.
2. The `asc` CLI signed in with an App Store Connect API key (`asc auth status`). It's used for notarization.

Then:

```sh
scripts/release.sh
```

The script archives, signs with Developer ID, notarizes and staples the app, builds a DMG, then notarizes and staples the DMG as well. Output: `build/release/Ampleroom-<version>.dmg` plus its SHA-256 checksum. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml` before each release.
