import Foundation
import AppKit

struct CleanupCategory: Identifiable {
    let id: String
    let name: String
    let icon: String
    let explanation: String
    var items: [ChangeItem] = []
    var isScanning = false
    var size: Int64 { items.reduce(0) { $0 + $1.sizeBytes } }
}

/// Scans the well-known junk locations and produces ChangeItems.
/// Never deletes anything itself. Categories declare *what* to look at as
/// Specs; `buildItems` sizes them in parallel and materializes the results.
enum CleanupScanner {

    static let fm = FileManager.default
    static var home: String { SafetyRules.home }

    /// A removal candidate before sizing.
    struct Spec {
        let path: String
        let group: String
        var risk: RiskLevel = .low
        var note: String = ""
        var action: ChangeAction = .moveToTrash
        var selected: Bool = true
    }

    static func categories() -> [CleanupCategory] {
        [
            CleanupCategory(id: "usercache", name: "User App Caches", icon: "archivebox",
                            explanation: "Per-app caches in ~/Library/Caches. Apps rebuild these automatically."),
            CleanupCategory(id: "logs", name: "Logs & Diagnostics", icon: "doc.text",
                            explanation: "Application logs, crash reports, and diagnostic files."),
            CleanupCategory(id: "browser", name: "Browser Caches", icon: "globe",
                            explanation: "Cache data for Safari, Chrome, Firefox, Edge, Arc, and Brave. Does not touch history, cookies, or passwords."),
            CleanupCategory(id: "dev", name: "Developer Junk", icon: "hammer",
                            explanation: "Xcode DerivedData, simulator caches, and package-manager caches (npm, yarn, pnpm, CocoaPods, Gradle, pip, cargo, Homebrew)."),
            CleanupCategory(id: "appcache", name: "App-Specific Caches", icon: "app.badge",
                            explanation: "Large caches kept by Spotify, Slack, Teams, Discord, Dropbox, and similar apps."),
            CleanupCategory(id: "orphans", name: "Orphaned App Data", icon: "questionmark.folder",
                            explanation: "Support files, caches, and preferences left behind by apps that are no longer installed. Reviewed conservatively — anything ambiguous is left unselected."),
            CleanupCategory(id: "installers", name: "Installer Files", icon: "shippingbox",
                            explanation: "Disk images and package installers in Downloads and Homebrew caches."),
            CleanupCategory(id: "artifacts", name: "Project Build Artifacts", icon: "folder.badge.gearshape",
                            explanation: "node_modules, target, .build, dist, and venv folders in your project directories. Projects touched in the last 7 days are left unselected."),
            CleanupCategory(id: "trash", name: "Trash", icon: "trash",
                            explanation: "Contents of your Trash. Emptying is permanent.")
        ]
    }

    static func scan(categoryID: String,
                     cancelled: CancelFlag? = nil,
                     onProgress: ((String) -> Void)? = nil) -> [ChangeItem] {
        if cancelled?.value == true { return [] }
        switch categoryID {
        case "usercache": return scanUserCaches(cancelled: cancelled, onProgress: onProgress)
        case "logs": return scanLogs(cancelled: cancelled, onProgress: onProgress)
        case "browser": return scanBrowserCaches(cancelled: cancelled, onProgress: onProgress)
        case "dev": return scanDeveloper(cancelled: cancelled, onProgress: onProgress)
        case "appcache": return scanAppCaches(cancelled: cancelled, onProgress: onProgress)
        case "orphans": return scanOrphans(cancelled: cancelled, onProgress: onProgress)
        case "installers": return scanInstallers(cancelled: cancelled, onProgress: onProgress)
        case "artifacts": return scanArtifacts(cancelled: cancelled, onProgress: onProgress)
        case "trash": return scanTrash(cancelled: cancelled, onProgress: onProgress)
        default: return []
        }
    }

    // MARK: - Helpers

    static func children(of dir: String) -> [String] {
        (try? fm.contentsOfDirectory(atPath: dir))?.map { dir + "/" + $0 } ?? []
    }

    /// Sizes specs in parallel; keeps the ones that exist and meet the
    /// threshold, largest first.
    static func buildItems(_ specs: [Spec], minSize: Int64,
                           cancelled: CancelFlag? = nil,
                           onProgress: ((String) -> Void)? = nil) -> [ChangeItem] {
        guard !specs.isEmpty else { return [] }
        var results = [ChangeItem?](repeating: nil, count: specs.count)
        results.withUnsafeMutableBufferPointer { buffer in
            DispatchQueue.concurrentPerform(iterations: specs.count) { index in
                if cancelled?.value == true { return }
                let spec = specs[index]
                onProgress?(spec.path)
                guard fm.fileExists(atPath: spec.path) else { return }
                let size = FileSizer.size(of: spec.path, cancelled: cancelled)
                if cancelled?.value == true { return }
                guard size >= minSize else { return }
                buffer[index] = ChangeItem(target: spec.path, action: spec.action,
                                           sizeBytes: size, risk: spec.risk,
                                           note: spec.note, group: spec.group,
                                           isSelected: spec.selected)
            }
        }
        return results.compactMap { $0 }.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    // MARK: - Categories

    static func scanUserCaches(cancelled: CancelFlag? = nil,
                               onProgress: ((String) -> Void)? = nil) -> [ChangeItem] {
        let skip: Set<String> = ["com.apple.aned", "com.apple.FaceTime", "CloudKit", "FamilyCircle"]
        let specs = children(of: home + "/Library/Caches").compactMap { path -> Spec? in
            let name = (path as NSString).lastPathComponent
            guard !skip.contains(name) else { return nil }
            return Spec(path: path, group: "User Caches",
                        risk: name.hasPrefix("com.apple.") ? .medium : .low,
                        note: "Cache for \(name). Rebuilt automatically on next launch.")
        }
        return buildItems(specs, minSize: 1024, cancelled: cancelled, onProgress: onProgress)
    }

    static func scanLogs(cancelled: CancelFlag? = nil,
                         onProgress: ((String) -> Void)? = nil) -> [ChangeItem] {
        let specs = children(of: home + "/Library/Logs").map { path in
            Spec(path: path, group: "User Logs",
                 note: "Log data for \((path as NSString).lastPathComponent).")
        }
        return buildItems(specs, minSize: 1024, cancelled: cancelled, onProgress: onProgress)
    }

    static func scanBrowserCaches(cancelled: CancelFlag? = nil,
                                  onProgress: ((String) -> Void)? = nil) -> [ChangeItem] {
        let entries: [(String, String)] = [
            (home + "/Library/Caches/Google/Chrome", "Chrome"),
            (home + "/Library/Caches/com.apple.Safari", "Safari"),
            (home + "/Library/Caches/Firefox", "Firefox"),
            (home + "/Library/Caches/com.microsoft.edgemac", "Edge"),
            (home + "/Library/Caches/company.thebrowser.Browser", "Arc"),
            (home + "/Library/Caches/BraveSoftware", "Brave"),
            (home + "/Library/Application Support/Google/Chrome/Default/Service Worker/CacheStorage", "Chrome Service Workers")
        ]
        let specs = entries.map { path, browser in
            Spec(path: path, group: "Browser Caches",
                 note: "\(browser) cache. History, bookmarks, cookies, and passwords are not affected.")
        }
        return buildItems(specs, minSize: 1024, cancelled: cancelled, onProgress: onProgress)
    }

    static func scanDeveloper(cancelled: CancelFlag? = nil,
                              onProgress: ((String) -> Void)? = nil) -> [ChangeItem] {
        func dev(_ path: String, _ note: String,
                 risk: RiskLevel = .low, selected: Bool = true) -> Spec {
            Spec(path: home + path, group: "Developer", risk: risk, note: note, selected: selected)
        }
        let specs = [
            dev("/Library/Developer/Xcode/DerivedData", "Xcode DerivedData — rebuilt on next build."),
            dev("/Library/Developer/CoreSimulator/Caches", "Simulator caches."),
            dev("/Library/Developer/Xcode/iOS DeviceSupport",
                "Debug symbols for old iOS versions. Re-downloaded when a device connects.",
                risk: .medium, selected: false),
            dev("/Library/Caches/com.apple.dt.Xcode", "Xcode download cache."),
            dev("/.npm/_cacache", "npm cache."),
            dev("/.yarn/cache", "Yarn cache."),
            dev("/Library/pnpm/store", "pnpm content-addressable store."),
            dev("/Library/Caches/CocoaPods", "CocoaPods cache."),
            dev("/.gradle/caches", "Gradle build cache."),
            dev("/Library/Caches/pip", "pip download cache."),
            dev("/.cargo/registry/cache", "Cargo crate cache."),
            dev("/Library/Caches/Homebrew", "Homebrew downloads. `brew` re-fetches as needed."),
            dev("/Library/Caches/go-build", "Go build cache.")
        ]
        return buildItems(specs, minSize: 1024 * 1024, cancelled: cancelled, onProgress: onProgress)
    }

    static func scanAppCaches(cancelled: CancelFlag? = nil,
                              onProgress: ((String) -> Void)? = nil) -> [ChangeItem] {
        let entries: [(String, String)] = [
            (home + "/Library/Application Support/Spotify/PersistentCache", "Spotify streaming cache."),
            (home + "/Library/Application Support/Slack/Cache", "Slack cache."),
            (home + "/Library/Application Support/Slack/Service Worker/CacheStorage", "Slack service-worker cache."),
            (home + "/Library/Application Support/discord/Cache", "Discord cache."),
            (home + "/Library/Application Support/Microsoft/Teams/Cache", "Microsoft Teams cache."),
            (home + "/Library/Containers/com.microsoft.teams2/Data/Library/Caches", "Teams (new) cache."),
            (home + "/Library/Application Support/Code/Cache", "VS Code cache."),
            (home + "/Library/Application Support/Code/CachedData", "VS Code cached data."),
            (home + "/Library/Application Support/zoom.us/AutoUpdater", "Zoom old installers."),
            (home + "/Library/Application Support/Dropbox/Cache", "Dropbox cache.")
        ]
        let specs = entries.map { Spec(path: $0.0, group: "App Caches", note: $0.1) }
        return buildItems(specs, minSize: 1024 * 1024, cancelled: cancelled, onProgress: onProgress)
    }

    /// Conservative orphan detection: reverse-DNS folders/plists whose bundle
    /// ID is not installed and not Apple's.
    /// Precompiled once; the pattern is a constant so failure is impossible
    /// in practice, but we degrade gracefully instead of force-trying.
    static let bundleIDRegex = try? NSRegularExpression(
        pattern: "^[A-Za-z0-9-]+\\.[A-Za-z0-9-]+\\.[A-Za-z0-9-.]+$")

    /// Installer receipts (pkgutil) — used to *name* which package left an
    /// orphan behind. Receipts persist after manual app deletion, so they
    /// attribute leftovers; they can't prove software is still installed.
    static func installerReceiptIDs() -> Set<String> {
        guard Shell.exists("/usr/sbin/pkgutil") else { return [] }
        let output = Shell.run("/usr/sbin/pkgutil", ["--pkgs"], timeout: 10)
        guard output.succeeded else { return [] }
        return Set(output.stdout.split(separator: "\n")
            .map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty })
    }

    /// Same-family match between a bundle-id-ish name and a receipt id.
    static func receiptFamilyMatch(_ id: String, in receipts: Set<String>) -> String? {
        receipts.first { receipt in
            id == receipt || id.hasPrefix(receipt + ".") || receipt.hasPrefix(id + ".")
        }
    }

    static func scanOrphans(cancelled: CancelFlag? = nil,
                            onProgress: ((String) -> Void)? = nil) -> [ChangeItem] {
        let installed = installedBundleIDs()
        let receipts = installerReceiptIDs()
        guard let bundleIDPattern = bundleIDRegex else { return [] }

        func looksLikeBundleID(_ name: String) -> Bool {
            let base = name.hasSuffix(".plist") ? String(name.dropLast(6)) : name
            let range = NSRange(base.startIndex..., in: base)
            return bundleIDPattern.firstMatch(in: base, range: range) != nil
        }
        func owner(of name: String) -> String {
            let base = name.hasSuffix(".plist") ? String(name.dropLast(6)) : name
            return base.lowercased()
        }
        var launchServicesAnswers: [String: Bool] = [:]
        func isOrphan(_ name: String) -> Bool {
            let id = owner(of: name)
            guard looksLikeBundleID(name) else { return false }
            guard !id.hasPrefix("com.apple.") && !id.hasPrefix("group.com.apple.") else { return false }
            if installed.contains(where: { id == $0 || id.hasPrefix($0 + ".") || $0.hasPrefix(id + ".") }) {
                return false
            }
            // The folder scan only covers /Applications (one level deep) and
            // ~/Applications. Before calling anything orphaned, ask Launch
            // Services, which knows about apps anywhere — deeper folders,
            // external drives, Setapp and the like.
            let base = name.hasSuffix(".plist") ? String(name.dropLast(6)) : name
            if let known = launchServicesAnswers[id] { return !known }
            let known = isKnownToLaunchServices(base)
            launchServicesAnswers[id] = known
            return !known
        }

        let locations: [(String, String, RiskLevel)] = [
            (home + "/Library/Caches", "Orphaned Caches", .low),
            (home + "/Library/Application Support", "Orphaned App Support", .medium),
            (home + "/Library/Preferences", "Orphaned Preferences", .medium),
            (home + "/Library/Saved Application State", "Orphaned Saved State", .low),
            // Cookies and web storage can hold an app's sign-ins: review first.
            (home + "/Library/HTTPStorages", "Orphaned HTTP Storage", .medium),
            (home + "/Library/WebKit", "Orphaned WebKit Data", .medium)
        ]
        var specs: [Spec] = []
        for (dir, group, risk) in locations {
            if cancelled?.value == true { break }
            for path in children(of: dir) {
                if cancelled?.value == true { break }
                let name = (path as NSString).lastPathComponent
                guard isOrphan(name) else { continue }
                let id = owner(of: name)
                var note = "\(id) does not appear to be installed anymore."
                if let package = receiptFamilyMatch(id, in: receipts) {
                    note += " Originally installed via package \(package)."
                }
                specs.append(Spec(path: path, group: group, risk: risk,
                                  note: note,
                                  selected: risk == .low))
            }
        }
        return buildItems(specs, minSize: 4096, cancelled: cancelled, onProgress: onProgress)
    }

    /// True when Launch Services knows an app with this bundle ID, or with
    /// a parent ID (com.vendor.app for com.vendor.app.helper).
    static func isKnownToLaunchServices(_ bundleID: String) -> Bool {
        var parts = bundleID.split(separator: ".").map(String.init)
        while parts.count >= 3 {
            let candidate = parts.joined(separator: ".")
            if !NSWorkspace.shared.urlsForApplications(withBundleIdentifier: candidate).isEmpty {
                return true
            }
            parts.removeLast()
        }
        return false
    }

    static func installedBundleIDs() -> Set<String> {
        var ids = Set<String>()
        let dirs = ["/Applications", "/System/Applications",
                    "/System/Applications/Utilities", home + "/Applications",
                    "/Applications/Utilities"]
        for dir in dirs {
            for app in children(of: dir) where app.hasSuffix(".app") {
                if let bundle = Bundle(path: app), let id = bundle.bundleIdentifier {
                    ids.insert(id.lowercased())
                }
            }
            // One level of subfolders (e.g. /Applications/Adobe X/).
            for sub in children(of: dir) where !sub.hasSuffix(".app") {
                for app in children(of: sub) where app.hasSuffix(".app") {
                    if let bundle = Bundle(path: app), let id = bundle.bundleIdentifier {
                        ids.insert(id.lowercased())
                    }
                }
            }
        }
        // Running apps count as installed no matter where they live.
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier { ids.insert(id.lowercased()) }
        }
        return ids
    }

    static func scanInstallers(cancelled: CancelFlag? = nil,
                               onProgress: ((String) -> Void)? = nil) -> [ChangeItem] {
        let exts: Set<String> = ["dmg", "pkg", "iso", "xip", "mpkg"]
        var specs: [Spec] = []
        for dir in [home + "/Downloads", home + "/Library/Caches/Homebrew/downloads"] {
            for path in children(of: dir)
            where exts.contains((path as NSString).pathExtension.lowercased()) {
                // .iso images are often kept on purpose (virtual machines,
                // OS installers), so they're listed but left unselected.
                let isDiskImage = (path as NSString).pathExtension.lowercased() == "iso"
                specs.append(Spec(path: path,
                                  group: dir.contains("Homebrew") ? "Homebrew" : "Downloads",
                                  risk: isDiskImage ? .medium : .low,
                                  note: isDiskImage
                                    ? "Disk image. Often kept on purpose (e.g. for a virtual machine), so it's not selected."
                                    : "Installer file. Safe to remove after the app is installed.",
                                  selected: !isDiskImage))
            }
        }
        return buildItems(specs, minSize: 1024 * 1024, cancelled: cancelled, onProgress: onProgress)
    }

    static func scanArtifacts(cancelled: CancelFlag? = nil,
                              onProgress: ((String) -> Void)? = nil) -> [ChangeItem] {
        let artifactNames: Set<String> = ["node_modules", "target", ".build", "dist", "build", "venv", ".venv", "Pods", ".next", ".nuxt"]
        let cutoff = Date().addingTimeInterval(-7 * 24 * 3600)
        var specs: [Spec] = []

        for root in SafetyRules.purgeRoots where fm.fileExists(atPath: root) {
            if cancelled?.value == true { break }
            for project in children(of: root) {
                if cancelled?.value == true { break }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: project, isDirectory: &isDir), isDir.boolValue else { continue }
                let recent = (FileSizer.modificationDate(project) ?? .distantPast) > cutoff
                let projectName = (project as NSString).lastPathComponent
                let siblings = Set(children(of: project).map { ($0 as NSString).lastPathComponent })
                for artifact in children(of: project)
                where artifactNames.contains((artifact as NSString).lastPathComponent) {
                    let name = (artifact as NSString).lastPathComponent
                    // "build", "dist" and "target" are ordinary folder names
                    // too. Only pre-select when the project file that
                    // generates them is right next to them.
                    let generated = hasArtifactMarker(name: name, artifact: artifact, siblings: siblings)
                    var note = "\(name) in \(projectName)"
                    if recent { note += " — project modified within 7 days" }
                    if !generated { note += " — no matching project file found, so it may be real content" }
                    specs.append(Spec(path: artifact, group: "Build Artifacts",
                                      risk: recent || !generated ? .medium : .low,
                                      note: note + ".",
                                      selected: !recent && generated))
                }
            }
        }
        return buildItems(specs, minSize: 10 * 1024 * 1024, cancelled: cancelled, onProgress: onProgress)
    }

    /// Project files that produce each artifact folder.
    static let artifactMarkers: [String: [String]] = [
        "node_modules": ["package.json"],
        ".next": ["package.json"],
        ".nuxt": ["package.json"],
        "dist": ["package.json", "pyproject.toml", "setup.py"],
        "build": ["package.json", "build.gradle", "build.gradle.kts", "settings.gradle",
                  "CMakeLists.txt", "setup.py", "pyproject.toml"],
        "target": ["Cargo.toml", "pom.xml", "build.sbt"],
        ".build": ["Package.swift"],
        "Pods": ["Podfile"]
    ]

    /// True when the folder is evidently generated: its project file sits
    /// beside it (an .xcodeproj counts for "build"), or, for virtualenvs,
    /// it carries its own pyvenv.cfg.
    static func hasArtifactMarker(name: String, artifact: String, siblings: Set<String>) -> Bool {
        if name == "venv" || name == ".venv" {
            return fm.fileExists(atPath: artifact + "/pyvenv.cfg")
        }
        if name == "build" && siblings.contains(where: { $0.hasSuffix(".xcodeproj") }) { return true }
        return (artifactMarkers[name] ?? []).contains { siblings.contains($0) }
    }

    static func scanTrash(cancelled: CancelFlag? = nil,
                          onProgress: ((String) -> Void)? = nil) -> [ChangeItem] {
        let specs = children(of: home + "/.Trash").map {
            Spec(path: $0, group: "Trash", risk: .medium,
                 note: "Already in Trash. Removing is permanent.",
                 action: .deletePermanently)
        }
        return buildItems(specs, minSize: 1, cancelled: cancelled, onProgress: onProgress)
    }
}
