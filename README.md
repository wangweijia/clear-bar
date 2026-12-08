<div align="center">
  <img src="assets/logo.svg" alt="ClearBar Logo" width="112" height="112" />
  <h1>ClearBar</h1>
  <p><strong>A lightweight remote for native macOS menu bar switches.</strong></p>
  <p>macOS 26+ · Zero Screen Recording · Zero Accessibility · No Background Daemon · MIT</p>
</div>

## Features

- **Quick Peek** — Temporarily show hidden running apps and auto-hide them after 15s, 30s, 60s, or manually.
- **All Apps** — Toggle any app's native macOS Menu Bar visibility in one place. The list mirrors exactly what System Settings shows; ClearBar never adds or removes entries on its own.
- **Fix Mismatched Records** — If macOS binds an app's menu bar slot to a different app or an old build path (flagged with a warning), **Fix** resets that one record and relaunches the app after you confirm.
- **Clean Mode (`⌃⌥H`)** — Hide all third-party icons and ClearBar in one tap while keeping pinned apps visible. Press `⌃⌥H` or reopen ClearBar to restore (snapshots are persisted so even after a force-quit or reboot, reopening ClearBar lets you restore immediately).
- **Spotlight Actions (`⌘ + 3`)** — Trigger Clean Mode, Quick Peek, or per-app switches directly from Spotlight without keeping ClearBar open.
- **Native Polish** — Auto / Light / Dark appearance and instant English / 简体中文 switching.
- **Update Check** — Manually check GitHub Releases from Settings. ClearBar only tells you a new version exists and opens the release page; it never downloads or installs anything by itself.

## Install & Build

**From Releases:** Download `ClearBar.zip` from [GitHub Releases](https://github.com/limingming66/clear-bar/releases), move `ClearBar.app` to `/Applications`, and grant **Full Disk Access** on first launch.

**From Source (Xcode 27+):**

```bash
make run      # Build build/ClearBarDev.app and launch
make build    # Build Debug bundle
make release  # Clean Release build + build/ClearBar.zip
make clean    # Remove build artifacts
```

> Note: Spotlight Actions (`⌘ + 3`) require a build signed with an Apple certificate (such as the prebuilt Release); ad-hoc local builds won't appear in Spotlight.

## Permissions & Compatibility

ClearBar only needs **Full Disk Access** to read and update macOS's native Control Center menu bar list (`group.com.apple.controlcenter.plist`, verified on macOS 27.0). That file uses an undocumented format, so future macOS versions may break compatibility.

- **Reload Menu Bar:** Restarting the menu bar briefly refreshes system icons. ClearBar restarts `ControlCenter` on macOS 26 and `MenuBarAgent` on macOS 27.
- **Distribution:** Because it accesses a protected Group Container outside the App Sandbox, ClearBar is distributed directly via Developer ID rather than the Mac App Store.
- **What it changes:** Normally only the `isAllowed` switch of existing entries. The sole exception is **Fix**, which deletes the single mismatched record you confirmed.
- **Backup:** Before its first edit, ClearBar saves a one-time snapshot of the original plist to `~/Library/Application Support/ClearBar/controlcenter-backup.plist`. It is not refreshed afterwards, so it may not match a newer macOS version.
- **Network:** None in the background. The only request is to the GitHub Releases API when you click **Check for Updates**.
- **Other permissions:** Never requests Screen Recording or Accessibility.

### If the menu bar stays hidden

If ClearBar is force-quit or crashes while Clean Mode is on, reopen ClearBar (from Spotlight or Finder) or press `⌃⌥H` to restore the hidden icons.

## Author

Marco Lee ([@limingming66](https://github.com/limingming66))

## License

[MIT](LICENSE)
