<div align="center">

<h1>SSHFS Deck</h1>

<p>A lightweight, clean native macOS GUI for managing <code>sshfs</code> mounts from <code>~/.ssh/config</code></p>

<p>
  <a href="./README.md">中文文档</a> ·
  <a href="#features">Features</a> ·
  <a href="#requirements">Requirements</a> ·
  <a href="#build--install">Build &amp; Install</a> ·
  <a href="#faq">FAQ</a>
</p>

<p>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-blue?logo=apple" alt="macOS 14.0+">
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-orange?logo=swift" alt="SwiftUI">
  <img src="https://img.shields.io/badge/Backend-FUSE--T%20%7C%20macFUSE-teal" alt="FUSE-T | macFUSE">
  <img src="https://img.shields.io/badge/License-MIT-green" alt="MIT License">
</p>

</div>

---

## Features

- **Automatic `~/.ssh/config` sync**: Recursively parses `Include` directives, inherits wildcard `Host *` defaults (OpenSSH first-match-wins semantics), supports multiple aliases, `Port`, `IdentityFile`, and `ProxyJump`, and watches the file for live updates.
- **Zero-config first-time mount**: Clicking **Mount** on an unconfigured host automatically creates `~/Mounts/<alias>`, persists sensible defaults, and mounts immediately.
- **Non-blocking mount / unmount workflow**: Reads the kernel mount table directly via `getfsstat(..., MNT_NOWAIT)` with pure-lexical path normalization (`MountPath`)—never calls `stat()` on stale NFS/FUSE-T mountpoints, preventing UI freezes on network drops. Includes search, filtering (`All` / `Mounted` / `Pinned`), pinning, hide/restore hosts, quick Finder/Terminal/Editor launch, path copy, one-click reconnect, force unmount, and unmount all.
- **Network-aware health checks & honest offline state**: Watches network changes with `NWPathMonitor` and verifies both active `ssh -s sftp` child sessions and real `SSH-` protocol banners (catching fake-TCP / TUN proxy / half-open drops without touching NFS or spamming SSH auth logs). Stale/disconnected mounts turn **orange (Offline)**, hide Finder/Editor shortcuts to prevent hanging Finder, show a status bar alert icon, and clean up orphaned `go-nfsv4` / `sshfs` daemons on force unmount or failed mounts.
- **Auto-detected editors & default apps**: Detects installed terminals (Terminal, iTerm2, Warp, Ghostty, kitty, Alacritty) and editors (VS Code, Cursor, Zed, Windsurf, VSCodium, Sublime Text, Antigravity), configurable in Settings.
- **Menu Bar scene groups**: Group hosts (e.g. `Lab`, `Work`) and mount/unmount an entire group or all pinned hosts from the menu bar with one click.
- **Lightweight notifications & disconnect alerts**: Native macOS banner alerts on unexpected disconnects (distinct from manual unmounts) with a one-click **Remount** action.
- **JSON config import / export**: Back up and migrate preferences and per-host mount settings (no keys or passwords) with one click.
- **Launchpad + Menu Bar dual entry**: Standard `.app` bundle (~2.6 MB, zero external dependencies) for Launchpad/Spotlight plus an optional minimalist menu bar popover.
- **Smart error hints & interactive fallback**: Uses `BatchMode=yes` to avoid hanging GUI calls, maps common SSH/SSHFS errors to clear messages, and offers a one-click **Mount in Terminal** action for password or 2FA hosts.
- **Per-host tuning & live command preview**: Customize remote path (`~` / `~/path` normalized automatically), local mount point, `volname`, `reconnect`, `defer_permissions`, `auto_cache`, `follow_symlinks`, compression (`-C`), auto-mount on launch, and extra `-o` flags.
- **Guided dependency setup & backend detection**: Works out of the box with **FUSE-T** (kext-free) or **macFUSE**. When `sshfs` is missing, an inline banner offers one-click installation in Terminal (including Homebrew if needed).
- **Connection diagnostics & auth guide**: Step-by-step checks for local backend, `ProxyJump` bastion host, target SSH auth, and local mount directory—with one-click `ssh-add --apple-use-keychain`, `ssh-copy-id`, and `ssh -v` actions.

## Requirements

- macOS 14.0+ (build script defaults to Apple Silicon `arm64`)
- Apple Command Line Tools (`xcode-select --install`)
- Either:
  - **FUSE-T (recommended, no kext required)**:
    ```bash
    brew tap macos-fuse-t/homebrew-cask
    brew install fuse-t fuse-t-sshfs
    ```
  - **macFUSE + sshfs**:
    ```bash
    brew install --cask macfuse
    brew install gromgit/fuse/sshfs-mac
    ```

## Build & Install

```bash
git clone https://github.com/Jerferr/SSHFSDeck.git
cd SSHFSDeck
./scripts/build.sh

rm -rf "/Applications/SSHFS Deck.app"
cp -R "build/SSHFS Deck.app" "/Applications/SSHFS Deck.app"
open "/Applications/SSHFS Deck.app"
```

## Tests

```bash
./scripts/test.sh
```

## Local Data

- App preferences & host configs: `~/Library/Application Support/SSHFSDeck/config.json`
- Default mount root: `~/Mounts/`
- SSH config source: `~/.ssh/config` (configurable in Settings)

Everything stays strictly local—no telemetry or external network calls.

## License

[MIT License](./LICENSE)
