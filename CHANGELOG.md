# Changelog

Every Marmot release, newest first. Downloads are on [GitHub Releases](https://github.com/Kasakir-AI/Marmot/releases).

## 1.1.1 (2026-12-22)

A fix for the Permissions checklist on macOS 27.

- **Full Disk Access shows correctly again.** On macOS 27, Marmot checked a file that macOS no longer lets any app read, so Settings → Permissions said "Not granted" even when Full Disk Access was turned on. Marmot now checks several places that only Full Disk Access can open, and the row turns green when access is on. The same fix applies to the first-run guide and the warning before a cleanup.

## 1.1.0 (2026-12-22)

Marmot 1.1.0 fixes the cases where uninstalling an app got stuck, adds ways to stop and undo bigger jobs, and makes every cleanup a little safer.

##### Uninstalling works in more places
- **Apps in your own Applications folder can be uninstalled.** Apps in `~/Applications` used to be skipped by a safety rule. They're removed like any other app now. Only the app itself can go, never the folder.
- **App data that macOS briefly locks is removed too.** Right after an app is removed, macOS keeps its sandbox data locked for a moment, so those items used to fail. Marmot now waits and tries again.
- **Retry failed items.** If anything still couldn't be removed, the results show a **Retry failed items** button.
- **Unused Apps** quits a running app first and honors Time Capsule, the same as the Uninstaller.

##### Stop and undo
- **Cancel long jobs.** Cleanup scans, Smart Scan (in the window and the menu bar), Big Files and applying a plan show their progress and can be cancelled. Whatever already happened stays listed.
- **Restore a whole clean.** History groups everything by run, so you can put back a whole cleanup in one click, and search by file or tool. The Undo message now stays until you close it.
- **Disable startup items without deleting them.** Launch agents and daemons can be turned off and back on later. Marmot shows the exact commands first.

##### Safer cleanups
- The Trash is no longer checked for you after a scan, so emptying it never happens by surprise, and a rescan keeps the categories you unchecked.
- Leftover matching is stricter: an app's name only matches inside Application Support, and launch items must match its bundle ID exactly.
- "Clean Diagnostic Reports" in Maintenance moves the reports to the Trash and respects Protected Paths, instead of deleting them for good.
- Disk Map can now remove files from Documents, Desktop and other personal folders. They're marked high-risk, never pre-selected, and go to the Trash.
- Stronger checks right before removal: folders reached through shortcuts (symlinks), overly broad project folders and duplicate copies that are really the same file are all refused.
- Time Capsule archives keep app signatures, so a restored app still opens.

##### Settings and permissions
- A new **Permissions** checklist shows what Marmot can access (Full Disk Access, App Management, Automation, Notifications) and opens the right System Settings page for each.
- **Open at Login** is a new option, off unless you turn it on. Autopilot rules and alerts run only while Marmot is open.
- Homebrew upgrades in App Updates ask first and show the exact command.

##### Smaller fixes
- Disk Map labels are easier to read, VoiceOver names every checkbox, the command palette works with the arrow keys, and Settings fits the window.
- A battery reporting "Normal" health no longer lowers the health score.
- Steadier live stats and quieter background work.

## 1.0.4 (2026-11-26)

- **Clearer help when uninstalling an app is blocked.** macOS only lets Marmot remove other apps if you turn on Marmot under App Management in System Settings. When that's off, the results now say so and show an **Open Settings** button that takes you straight there. Quit and reopen Marmot after turning it on.

## 1.0.3 (2026-11-26)

- **Startup items work again in the downloaded app.** Marmot 1.0.2 couldn't ask macOS for permission to read your login items, so the list came up empty. Marmot can now ask, and the one-time Automation prompt appears the first time you open Startup.
- **Moving files to the Trash is more reliable.** When Marmot can't move something to the Trash directly, it asks Finder to do it. That fallback was blocked in 1.0.2 and works again.

## 1.0.2 (2026-11-21)

- Marmot is signed with Developer ID and notarized by Apple. The new disk image opens through the normal macOS security checks.

## 1.0.1 (2026-11-18)

A safety fix for the protection that keeps your important files out of every cleanup.

- **Protected folders stay protected, however a path is written.** Marmot checks every item again right before removing it, and never touches areas like your device backups, Documents, Photos, Mail or keychains. A path written with an extra "." in it (for example `Application Support/./MobileSync`) could slip past that last check even though it points into a protected folder. Marmot now refuses such paths outright.
- Nothing else changes in how you use Marmot. Your settings, History and Autopilot rules are kept.

## 1.0.0 (2026-11-14)

Marmot 1.0.0 is a fresh start for the free, open-source Mac cleaner that shows you everything before it changes anything. It's the same app, with a new version number and a clean release history.

- **Clean:** Cleanup, Autopilot, Duplicates and Big Files free up space. Every change is a plan you review first, with a dry run, and removals go to the Trash so you can restore them from History.
- **Apps:** the Uninstaller removes apps along with their leftovers, with Reset and Time Capsule. Unused Apps and App Updates help with the rest.
- **System:** Disk Map, Startup Items, Maintenance, Live Status and the menu bar monitor show what's happening on your Mac.
- **Already using Marmot?** This update installs over your current version and keeps your settings, History and Autopilot rules.
- **Homebrew:** install with `brew install --cask kasakir-ai/tap/marmot`. If you installed from the old `kasakir-ai/marmot` tap, follow the one-time steps in the [tap's README](https://github.com/Kasakir-AI/homebrew-tap#moving-from-the-old-marmot-tap).
- Requires macOS 26 (Tahoe) or later.
