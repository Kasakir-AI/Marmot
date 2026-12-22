# Marmot

A free, open-source Mac cleaner that shows you exactly what it will change before it changes anything.

Marmot cleans caches and junk, uninstalls apps along with their leftovers, finds duplicates and big files, maps your disk, and monitors your system. It's a native Swift app for macOS 26, MIT-licensed, and it updates itself.

![Marmot dashboard](docs/screenshot-dashboard.jpeg)

<p align="center">
  <img src="docs/screenshot-diskmap.png" width="49%" alt="Disk Map" />
  <img src="docs/screenshot-cleanup.png" width="49%" alt="Cleanup" />
</p>
<p align="center">
  <img src="docs/screenshot-maintenance.png" width="49%" alt="Maintenance" />
  <img src="docs/screenshot-status.png" width="49%" alt="Live Status" />
</p>

## Install

Requires an Apple Silicon Mac with macOS 26 (Tahoe) or later.

```sh
brew install --cask kasakir-ai/tap/marmot
```

Installed from the old `kasakir-ai/marmot` tap? See [moving from the old tap](https://github.com/Kasakir-AI/homebrew-tap#moving-from-the-old-marmot-tap).

Or download the latest disk image from [Releases](https://github.com/Kasakir-AI/Marmot/releases), open it, and drag Marmot into Applications. The release is signed with Developer ID and notarized by Apple.

## How it works

Nothing is removed without you seeing it first. Every cleanup, uninstall or maintenance task becomes a plan you can review:

1. **Review:** every file and command, with its size, a risk level and a plain explanation. Uncheck anything.
2. **Dry run:** see what would happen without touching the disk.
3. **Apply:** files go to the Trash, not straight to deletion, and you can restore them from History.

Right before removal, every path is checked again against protected areas (Documents, Photos, Mail, iCloud Drive, device backups and others). High-risk items are never selected for you.

## What's in it

**Clean**
- **Cleanup:** caches, logs, browser caches, developer junk (Xcode, npm, Homebrew and more), leftovers from deleted apps, old installers, stale build folders
- **Autopilot:** cleaning rules that run on a schedule, like "browser caches weekly". Rules run while Marmot is open; turn on **Open at Login** in Settings to keep them going
- **Duplicates:** files with identical content; you choose which copy to keep
- **Big Files:** files over 100 MB, filterable by size and age

**Apps**
- **Uninstaller:** removes an app and its preferences, caches, containers and launch agents, from `/Applications` or your own `~/Applications` folder. Drag an app onto the window or Dock icon to start. **Reset** clears an app's data without removing it, and **Time Capsule** zips everything up first so you can undo an uninstall later.
- **Unused Apps:** apps you haven't opened in 3, 6 or 12 months
- **App Updates:** outdated apps from Homebrew, Sparkle and the App Store, with optional background checks

**System**
- **Disk Map:** a treemap of your disk that shows which folders grew since the last scan, and a timeline of how they changed
- **Startup Items:** login items, launch agents and daemons explained, with a notification when a new one appears. Disable a launch agent without deleting it, and turn it back on later
- **Maintenance:** flush DNS, rebuild Spotlight, thin Time Machine snapshots and more, each showing its exact command first
- **Live Status:** CPU, GPU, memory, disk, network and battery, a speed test, and a health score that shows what each factor costs
- **Menu bar:** live CPU usage, with a mini dashboard when you click it
- **History:** everything Marmot did, including dry runs, grouped by run and searchable. Restore one file or a whole clean in one click

Long scans and cleanups show their progress and can be cancelled. Settings has a **Permissions** checklist that shows which macOS permissions Marmot has (Full Disk Access, App Management, Automation, Notifications) and opens the right System Settings page for each.

Press ⌘K for the command palette (try "uninstall slack" or "files over 2gb", then use the arrow keys) and ⌘1–9 to switch between the first nine tools. There are five color themes in Settings.

## How it compares

| | 🐿️ **Marmot** | CleanMyMac | AppCleaner | DaisyDisk |
|---|:---:|:---:|:---:|:---:|
| 💵 **Price** | Free | Paid, from $3.33/mo | Free | $9.99 one-time |
| 🔓 **Open source** | ✅ MIT | ❌ | ❌ | ❌ |
| 💻 **Runs on** | macOS 26+ | macOS 11+ | macOS 15+ ¹ | macOS 10.13+ |
| 🧹 **Junk & cache cleanup** | ✅ | ✅ | ❌ | ❌ |
| 🗑️ **Uninstaller that finds leftovers** | ✅ | ✅ | ✅ | ❌ |
| 🪞 **Duplicate finder** | ✅ | ✅ | ❌ | ❌ |
| 🔍 **Large file finder** | ✅ | ✅ | ❌ | ✅ |
| 🗺️ **Visual disk map** | ✅ | ✅ ² | ❌ | ✅ |
| ⚡ **Startup items manager** | ✅ | ✅ | ❌ | ❌ |
| ⬇️ **App update checker** | ✅ | ✅ | ❌ | ❌ |
| 📊 **Menu bar system monitor** | ✅ | ✅ | ❌ | ❌ |
| 🛡️ **Malware removal** | ❌ | ✅ | ❌ | ❌ |
| ☁️ **Cloud storage scanning** | ❌ | ✅ | ❌ | ✅ |
| ♻️ **Can undo a removal** | ✅ ³ | ⚠️ Not always ⁴ | ✅ ⁵ | ❌ Deletes permanently |

¹ AppCleaner 3.7. Older versions support macOS 10.10 through 15.\
² Space Lens isn't included in the CleanMyMac Basic plan.\
³ Removals go to the Trash and can be restored from History. Emptying the Trash is the exception.\
⁴ CleanMyMac's support docs say Large & Old Files removes files permanently, bypassing the Trash.\
⁵ AppCleaner can undo the last removal.

Not in the table: Marmot's dry runs, scheduled cleaning, Disk Time Travel and alerts for new startup items. We haven't confirmed whether the other apps have these, so we left them out.

Checked on November 7, 2026 against each developer's website and support docs: [CleanMyMac](https://macpaw.com/cleanmymac) ([Large & Old Files](https://macpaw.com/support/cleanmymac/knowledgebase/large-and-old), [Space Lens](https://macpaw.com/support/cleanmymac/knowledgebase/space-lens), [Menu](https://macpaw.com/support/cleanmymac/knowledgebase/cleanmymac-menu)), [AppCleaner](https://freemacsoft.net/appcleaner/) ([release notes](https://freemacsoft.net/appcleaner/releasenotes.html)), [DaisyDisk](https://daisydiskapp.com/) ([deleting files](https://daisydiskapp.com/guide/3/en/DeletingFiles)). Apps change, so if something here is out of date, please open an issue.

## Full Disk Access

Marmot works without it, but some places it scans (Mail, other apps' containers) are hidden unless you grant it. Go to **System Settings → Privacy & Security → Full Disk Access**, turn on Marmot, then relaunch it.

## App Management

The Uninstaller needs it. macOS doesn't let one app delete another app unless you allow it. Go to **System Settings → Privacy & Security → App Management**, turn on Marmot, then quit and reopen it. Cleaning and the other tools work without it.

## Privacy and safety

- Marmot never runs as root. Tasks that need admin rights are labeled and use the normal macOS password prompt.
- It only goes online to check for updates (its own, and your apps' if you use App Updates) and to run the speed test. There's no analytics.
- You can add folders Marmot must never touch in **Settings → Protected Paths**.
- File names are quoted safely in every command, and the safety rules have their own test suite. See [SECURITY.md](SECURITY.md) for details.

## Updates

Marmot updates itself through [Sparkle](https://sparkle-project.org). Every update is checked against the project's signing key before it installs.

## Build from source

You need macOS 26 and full Xcode 26 (free from the App Store). Command Line Tools alone won't build it.

```sh
git clone https://github.com/Kasakir-AI/Marmot.git
cd Marmot
make run
```

The app is built in `build.noindex/Marmot.app`. Spotlight skips folders whose names end in `.noindex`, so a development build never shows up in Spotlight, Launchpad or search next to the Marmot you installed. `make clean` removes it.

[CONTRIBUTING.md](CONTRIBUTING.md) covers the code layout, testing, common build errors and the release process.

## Support

Marmot is free and will stay that way. If it helped you, you can [star the repo](https://github.com/Kasakir-AI/Marmot), [buy me a coffee on Ko-fi](https://ko-fi.com/kasakir) or [sponsor on GitHub](https://github.com/sponsors/Kasakir-AI).

### Sponsors

<!-- sponsors:start -->
<!-- This section is updated automatically. Edits here are overwritten. -->

No sponsors featured here yet. [Become the first](https://github.com/sponsors/Kasakir-AI)!
All sponsors: [SPONSORS.md](https://github.com/Kasakir-AI/.github/blob/main/SPONSORS.md).
<!-- sponsors:end -->

## License

MIT. Inspired by [Mole](https://github.com/tw93/mole); not affiliated with it.
