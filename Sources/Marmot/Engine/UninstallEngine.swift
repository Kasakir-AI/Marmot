import Foundation
import AppKit
import CoreServices

struct InstalledApp: Identifiable, Hashable {
    let id: String          // bundle path
    let name: String
    let bundleID: String
    let version: String
    let path: String
    let sizeBytes: Int64
    let lastUsed: Date?
    let icon: NSImage?

    var isRunning: Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier?.lowercased() == bundleID.lowercased()
        }
    }

    /// Sortable stand-in for the optional last-used date.
    var lastUsedOrDistantPast: Date { lastUsed ?? .distantPast }

    static func == (lhs: InstalledApp, rhs: InstalledApp) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// Copy with a computed size (sizes are filled in lazily after listing).
    func withSize(_ size: Int64) -> InstalledApp {
        InstalledApp(id: id, name: name, bundleID: bundleID, version: version,
                     path: path, sizeBytes: size, lastUsed: lastUsed, icon: icon)
    }
}

/// Finds installed apps and every remnant an uninstall should take with it:
/// containers, caches, preferences, logs, launch agents, and more.
enum UninstallEngine {

    static let fm = FileManager.default
    static var home: String { SafetyRules.home }

    // MARK: - Inventory

    /// Lists installed apps. With `computeSizes: false` this returns fast
    /// (no recursive size walk); callers can fill sizes in later via
    /// `FileSizer.size(of:)` + `withSize(_:)`.
    static func installedApps(computeSizes: Bool = false) -> [InstalledApp] {
        var apps: [InstalledApp] = []
        var dirs = SafetyRules.appLocations
        // One level of vendor subfolders.
        for dir in dirs {
            for sub in CleanupScanner.children(of: dir)
            where !sub.hasSuffix(".app") {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: sub, isDirectory: &isDir), isDir.boolValue {
                    dirs.append(sub)
                }
            }
        }
        for dir in dirs {
            for path in CleanupScanner.children(of: dir) where path.hasSuffix(".app") {
                guard let bundle = Bundle(path: path),
                      let bundleID = bundle.bundleIdentifier else { continue }
                let name = (bundle.infoDictionary?["CFBundleDisplayName"] as? String)
                    ?? (bundle.infoDictionary?["CFBundleName"] as? String)
                    ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                let version = (bundle.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "—"
                let lastUsed = lastUsedDate(for: path)
                apps.append(InstalledApp(
                    id: path,
                    name: name,
                    bundleID: bundleID,
                    version: version,
                    path: path,
                    sizeBytes: computeSizes ? FileSizer.size(of: path) : 0,
                    lastUsed: lastUsed,
                    icon: NSWorkspace.shared.icon(forFile: path)
                ))
            }
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// True "last opened" via Spotlight metadata, falling back to the
    /// filesystem access date (which backup tools often touch).
    static func lastUsedDate(for path: String) -> Date? {
        if let item = MDItemCreate(kCFAllocatorDefault, path as CFString),
           let date = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date {
            return date
        }
        return (try? URL(fileURLWithPath: path)
            .resourceValues(forKeys: [.contentAccessDateKey]))?.contentAccessDate
    }

    // MARK: - Remnant discovery

    /// Builds the full uninstall plan for an app: bundle + everything it left
    /// around the system, each entry explained.
    static func uninstallPlan(for app: InstalledApp) -> ChangePlan {
        let bundleSize = app.sizeBytes > 0 ? app.sizeBytes : FileSizer.size(of: app.path)
        var items: [ChangeItem] = [
            ChangeItem(target: app.path, action: .moveToTrash, sizeBytes: bundleSize,
                       risk: .low, note: "The application bundle itself.",
                       group: "Application")
        ]
        items += remnants(bundleID: app.bundleID, appName: app.name)
        return ChangePlan(title: "Uninstall \(app.name)", source: "Uninstall", items: items)
    }

    /// "Factory reset" for a misbehaving app: clears its caches, preferences,
    /// containers, and saved state — the app itself stays installed. Only
    /// trash-first file actions; launch items are left alone.
    static func resetPlan(for app: InstalledApp) -> ChangePlan {
        let items = remnants(bundleID: app.bundleID, appName: app.name)
            .filter { $0.action == .moveToTrash }
        return ChangePlan(title: "Reset \(app.name)", source: "Reset", items: items)
    }

    /// Adds the quit step when the app is running, and a Time Capsule
    /// archive when the user asked for one. Shared by Uninstaller and Unused Apps.
    static func preparedPlan(_ plan: ChangePlan, app: InstalledApp,
                             archiveDestination: URL?) -> ChangePlan {
        var prefix: [ChangeItem] = []
        if app.isRunning {
            prefix.append(quitItem(for: app))
        }
        if let destination = archiveDestination {
            let paths = [app.path] + plan.items
                .filter { $0.action == .moveToTrash && $0.target != app.path }
                .map(\.target)
            prefix.append(ChangeItem(
                target: timeCapsuleCommand(destination: destination.path, paths: paths),
                action: .runCommand,
                note: "Archives the app and all its data to \(destination.lastPathComponent) before anything is removed.",
                group: PlanGroup.timeCapsule,
                verifyArchive: destination.path))
        }
        guard !prefix.isEmpty else { return plan }
        return ChangePlan(title: plan.title, source: plan.source, items: prefix + plan.items)
    }

    /// Quit step used before uninstall/reset when the app is running.
    static func quitItem(for app: InstalledApp) -> ChangeItem {
        ChangeItem(
            // By bundle ID, not name: a display name that doesn't match the
            // .app file makes AppleScript pop a "Where is …?" picker.
            target: Shell.osascriptCommand(script: Shell.quitAppScript, arguments: [app.bundleID]),
            action: .runCommand,
            note: "Quits \(app.name) first so its files aren't in use.",
            group: PlanGroup.beforeStarting,
            waitForExitOf: app.bundleID)
    }

    /// Remnants for an app that may or may not still be installed.
    static func remnants(bundleID: String, appName: String) -> [ChangeItem] {
        let id = bundleID
        var items: [ChangeItem] = []

        let fileLocations: [(String, String, String)] = [
            (home + "/Library/Application Support", "Application Support", "Settings and data stored by the app."),
            (home + "/Library/Caches", "Caches", "Cache files."),
            (home + "/Library/Containers", "Containers", "Sandboxed app data."),
            (home + "/Library/Group Containers", "Group Containers", "Shared app-group data."),
            (home + "/Library/Logs", "Logs", "Log files."),
            (home + "/Library/Saved Application State", "Saved State", "Window restore state."),
            (home + "/Library/WebKit", "WebKit Data", "Embedded web content data."),
            (home + "/Library/HTTPStorages", "HTTP Storage", "Network/cookie storage."),
            (home + "/Library/Cookies", "Cookies", "Cookie files."),
            (home + "/Library/Preferences", "Preferences", "App preferences.")
        ]

        for (dir, group, why) in fileLocations {
            for path in CleanupScanner.children(of: dir) {
                let name = (path as NSString).lastPathComponent
                guard let match = remnantMatch(name: name, bundleID: id, appName: appName, group: group) else { continue }
                let size = FileSizer.size(of: path)
                var item = ChangeItem(
                    target: path, action: .moveToTrash, sizeBytes: size,
                    risk: match.nameOnly ? .medium : .low,
                    note: why + (match.nameOnly ? " Matched by app name — verify it belongs to this app." : ""),
                    group: group)
                // Cache/log folders matched only by app name stay visible but
                // are not pre-selected.
                if match.nameOnly && (group == "Caches" || group == "Logs") {
                    item.isSelected = false
                }
                items.append(item)
            }
        }

        // Launch agents & daemons (user and system domains).
        let agentDirs = [
            (home + "/Library/LaunchAgents", "Launch Agents", ChangeAction.moveToTrash),
            ("/Library/LaunchAgents", "Launch Agents (system)", ChangeAction.runAdminCommand),
            ("/Library/LaunchDaemons", "Launch Daemons (system)", ChangeAction.runAdminCommand)
        ]
        for (dir, group, action) in agentDirs {
            for path in CleanupScanner.children(of: dir) {
                let name = (path as NSString).lastPathComponent
                guard launchItemMatches(name: name, bundleID: id) else { continue }
                if action == .runAdminCommand {
                    items.append(ChangeItem(
                        target: StartupEngine.systemItemRemovalCommand(for: path),
                        action: .runAdminCommand,
                        sizeBytes: FileSizer.size(of: path),
                        risk: .medium,
                        note: "Unloads the system launch item \((path as NSString).lastPathComponent) "
                            + "and moves it to your Trash (recoverable).",
                        group: group))
                } else {
                    items.append(ChangeItem(
                        target: path, action: .moveToTrash,
                        sizeBytes: FileSizer.size(of: path), risk: .low,
                        note: "Login/launch item installed by the app.", group: group))
                }
            }
        }

        return items.sorted { ($0.group, $1.sizeBytes) < ($1.group, $0.sizeBytes) }
    }

    struct RemnantMatch {
        let nameOnly: Bool
    }

    /// Bundle-ID match in every remnant folder. An exact app-name folder
    /// matches only in Application Support, plus Caches and Logs at medium
    /// risk (those two are not auto-selected).
    static func remnantMatch(name: String, bundleID: String, appName: String, group: String) -> RemnantMatch? {
        let n = name.lowercased()
        let idLower = bundleID.lowercased()
        let base = n.hasSuffix(".plist") ? String(n.dropLast(6)) : n
        if base == idLower || base.hasPrefix(idLower + ".") { return RemnantMatch(nameOnly: false) }
        // Group containers are often "<team>.<bundleid>".
        if base.hasSuffix("." + idLower) { return RemnantMatch(nameOnly: false) }
        guard base == appName.lowercased() else { return nil }
        if group == "Application Support" || group == "Caches" || group == "Logs" {
            return RemnantMatch(nameOnly: true)
        }
        return nil
    }

    /// Launch agents and daemons must match the bundle ID on dot boundaries
    /// and be `.plist` files, so a crafted filename cannot enter the admin command.
    static func launchItemMatches(name: String, bundleID: String) -> Bool {
        let n = name.lowercased()
        guard n.hasSuffix(".plist") else { return false }
        let id = bundleID.lowercased()
        return n == id + ".plist" || n.hasPrefix(id + ".") || n.contains("." + id + ".")
    }

    /// Builds the Time Capsule archive command. An existing destination is
    /// removed first so ditto never merges into an old zip.
    static func timeCapsuleCommand(destination: String, paths: [String]) -> String {
        let dest = Shell.quoted(destination)
        if paths.count == 1, let only = paths.first {
            return "rm -f \(dest) && /usr/bin/ditto -c -k --sequesterRsrc --keepParent \(Shell.quoted(only)) \(dest)"
        }
        // EXIT trap runs even when a later ditto fails, so a partial copy
        // cannot leak a multi-GB staging folder. The zip itself is outside STAGE_ROOT.
        var steps = [
            "rm -f \(dest)",
            "STAGE_ROOT=$(mktemp -d)",
            "trap 'rm -rf \"$STAGE_ROOT\"' EXIT",
            "STAGE=\"$STAGE_ROOT/Capsule\"",
            "mkdir -p \"$STAGE\""
        ]
        for (index, path) in paths.enumerated() {
            let name = (path as NSString).lastPathComponent
            steps.append("/usr/bin/ditto \(Shell.quoted(path)) \"$STAGE\"/\(Shell.quoted("\(index)-\(name)"))")
        }
        steps.append("/usr/bin/ditto -c -k --sequesterRsrc --keepParent \"$STAGE\" \(dest)")
        return steps.joined(separator: " && ")
    }
}
