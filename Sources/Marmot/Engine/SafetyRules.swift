import Foundation
import Darwin

/// Safety-first boundaries. A path must pass `isSafeToRemove` before the
/// executor will touch it, no matter what a scanner produced.
enum SafetyRules {

    static let home = FileManager.default.homeDirectoryForCurrentUser.path

    /// App install locations scanned by the uninstaller. Shared so the
    /// safety gate and the inventory never drift apart.
    static var appLocations: [String] {
        ["/Applications", home + "/Applications"]
    }

    /// Absolute prefixes that must never be removed, under any circumstances.
    static var systemProtectedPrefixes: [String] {
        [
            "/System", "/usr", "/bin", "/sbin", "/etc", "/opt", "/Library/Apple",
            "/private/var/db", "/Applications/Utilities",
            home + "/Library/Keychains",
            home + "/Library/Mail", home + "/Library/Messages",
            home + "/Library/Photos", home + "/Library/Mobile Documents",
            home + "/Library/Application Support/MobileSync", // device backups
            home + "/Library/Developer/Xcode/Archives" // signed app archives
        ]
    }

    /// User-content areas protected by default. Only the Duplicates module
    /// may remove explicitly chosen files here (allowUserFiles), and even
    /// then only via trash-first actions.
    static var userDataPrefixes: [String] {
        [
            home + "/Documents", home + "/Desktop", home + "/Pictures",
            home + "/Movies", home + "/Music"
        ]
    }

    static var protectedPrefixes: [String] { systemProtectedPrefixes + userDataPrefixes }

    /// Media library packages must never be reached into, even in
    /// allowUserFiles mode — removing internals corrupts the library.
    static let libraryPackageMarkers = [
        ".photoslibrary", ".musiclibrary", ".aplibrary", ".tvlibrary",
        ".imovielibrary", ".fcpbundle", ".migratedphotolibrary"
    ]

    /// Roots we are allowed to delete *inside* (never the root itself).
    static var allowedRoots: [String] {
        [
            home + "/Library/Caches",
            home + "/Library/Logs",
            home + "/Library/Application Support",
            home + "/Library/Containers",
            home + "/Library/Group Containers",
            home + "/Library/Preferences",
            home + "/Library/Saved Application State",
            home + "/Library/WebKit",
            home + "/Library/HTTPStorages",
            home + "/Library/Cookies",
            home + "/Library/LaunchAgents",
            home + "/Library/Developer",
            home + "/Library/pnpm",
            home + "/.Trash",
            home + "/.npm",
            home + "/.yarn",
            home + "/.cargo",
            home + "/.gradle",
            home + "/Downloads",
            home + "/Applications",
            "/Applications",
            "/Library/LaunchAgents",
            "/Library/LaunchDaemons",
            "/Library/Caches",
            "/private/var/folders",
            "/Library/Logs"
        ]
    }

    /// Extra roots allowed only for the project-artifact purge feature.
    static var purgeRoots: [String] {
        let defaults = ["/Projects", "/GitHub", "/dev", "/Code", "/Developer", "/Documents/GitHub", "/repos"]
            .map { home + $0 }
        let custom = UserDefaults.standard.stringArray(forKey: Prefs.purgePaths) ?? []
        return (defaults + custom).filter(isAcceptablePurgeRoot)
    }

    /// User-managed whitelist: paths the user never wants touched.
    static var whitelist: [String] {
        get { UserDefaults.standard.stringArray(forKey: Prefs.whitelist) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: Prefs.whitelist) }
    }

    static func isWhitelisted(_ path: String) -> Bool {
        whitelistMatches(path) { candidate, root in isSameOrInside(candidate, root) }
    }

    /// The first whitelisted path that sits strictly *inside* `path`.
    /// Removing `path` would carry that protected item to the Trash with
    /// it, so the executor skips the whole folder and names the culprit.
    static func whitelistedDescendant(of path: String) -> String? {
        let candidates = pathForms(path)
        return whitelist.first { entry in
            let roots = pathForms(entry)
            return candidates.contains { candidate in
                roots.contains { isStrictlyInside($0, candidate) }
            }
        }
    }

    /// The core gate. Conservative: on any doubt, refuse.
    /// `allowUserFiles` is used only by the Duplicates module, where the user
    /// hand-picks individual files inside their own content folders.
    static func isSafeToRemove(_ path: String,
                               allowPurgeRoots: Bool = false,
                               allowUserFiles: Bool = false,
                               extraRoots: [String] = []) -> Bool {
        let p = normalize(path)

        // Basic sanity. NUL bytes are rejected outright: a path truncated at
        // an embedded NUL by a C API could name a different file than the one
        // that was previewed and validated.
        guard p.hasPrefix("/"), !p.contains(".."), p.count > 1,
              !p.contains("\0"), !hasDotOrEmptySegment(p) else { return false }
        // Never the home dir or a bare volume/top-level path. Depth 2 must
        // stay legal — every app bundle is "/Applications/Name.app" — so the
        // real shallow-path defense is the allowlist below (a depth-2 path
        // only survives if it sits strictly inside an allowed root).
        let components = p.split(separator: "/")
        guard components.count >= 2 else { return false }
        guard pathKey(p) != pathKey(home) else { return false }

        // Never inside a media library package.
        let lower = pathKey(p)
        if libraryPackageMarkers.contains(where: { lower.contains($0) }) { return false }
        // Only user-picked folders can hold a media library; cache and build
        // folders are never walked, so large junk folders stay cleanable.
        if (allowUserFiles || !extraRoots.isEmpty) && directoryContainsLibraryPackage(p) { return false }

        // Never an always-protected area, anything inside one, or a folder
        // that contains one (e.g. ~/Library/Developer/Xcode holds Archives).
        for prefix in systemProtectedPrefixes {
            let n = normalize(prefix)
            if isSameOrInside(p, n) || isStrictlyInside(n, p) { return false }
        }
        if let resolved = resolvedPathIfPresent(p) {
            for prefix in systemProtectedPrefixes {
                let n = normalize(prefix)
                if isSameOrInside(resolved, n) || isStrictlyInside(n, resolved) { return false }
            }
            let resolvedLower = pathKey(resolved)
            if libraryPackageMarkers.contains(where: { resolvedLower.contains($0) }) { return false }
        }
        // Folders the user explicitly picked for this plan (e.g. Duplicates
        // scan folders), minus anything too broad or system-owned.
        let extras = extraRoots.filter(isAcceptableExtraRoot)

        // User-content areas are protected unless explicitly unlocked — by
        // user-files mode, by a project folder the user registered inside
        // them (e.g. ~/Documents/GitHub), or by a folder picked for this plan.
        if !allowUserFiles
            && !(allowPurgeRoots && isInsideUserDataPurgeRoot(p))
            && !isInside(p, anyOf: extras) {
            for prefix in userDataPrefixes {
                let n = normalize(prefix)
                if isSameOrInside(p, n) || isStrictlyInside(n, p) { return false }
            }
        }

        // Must be strictly inside (not equal to) an allowed root.
        var roots = allowedRoots
        if allowPurgeRoots { roots += purgeRoots }
        if allowUserFiles { roots += userDataPrefixes }
        roots += extras
        let matching = roots.map(normalize).filter { isStrictlyInsideExact(p, $0) }
        guard let root = matching.max(by: { $0.count < $1.count }) else { return false }

        if isHomeApplicationsRoot(root) && !isAllowedHomeApplicationsPath(p) { return false }

        // A symlink standing in for the root would send every removal under
        // it somewhere else. realpath then re-checks protected prefixes.
        if isSymlink(root) { return false }
        if let resolvedRoot = resolvedPathIfPresent(root) {
            for prefix in systemProtectedPrefixes where isSameOrInside(resolvedRoot, normalize(prefix)) {
                return false
            }
        }

        // The string checks above only mean something if the path really
        // lives where it says. A symlinked folder between the root and the
        // item would send the removal somewhere else entirely.
        guard !traversesSymlink(p, below: root) else { return false }

        return true
    }

    /// True when `p` sits strictly inside one of `roots`.
    /// Grants permission, so it matches exactly (see "Path comparison").
    static func isInside(_ p: String, anyOf roots: [String]) -> Bool {
        roots.contains { isStrictlyInsideExact(p, normalize($0)) }
    }

    /// Project folders the user keeps inside a protected content area, such
    /// as ~/Documents/GitHub (GitHub Desktop's default). Only a strict
    /// subfolder counts: a purge root of ~/Documents itself never unlocks the
    /// whole folder.
    static func isInsideUserDataPurgeRoot(_ p: String) -> Bool {
        let unlocked = purgeRoots.map(normalize).filter { root in
            !root.contains("..") && userDataPrefixes.contains { isStrictlyInsideExact(root, normalize($0)) }
        }
        return isInside(p, anyOf: unlocked)
    }

    /// Settings uses this to reject a purge folder that is too broad to
    /// become a removal root.
    static func isAcceptablePurgeRoot(_ root: String) -> Bool {
        isAcceptableExtraRoot(root)
    }

    /// Short reason a folder cannot be a project purge root, or nil if it can.
    static func purgeRootRejectionReason(_ root: String) -> String? {
        let r = normalize(root)
        if r.isEmpty { return "Enter a folder path." }
        if isAcceptablePurgeRoot(r) { return nil }
        if pathKey(r) == pathKey(home) { return "The home folder is too broad." }
        if r.split(separator: "/").count < 2 { return "That path is too broad." }
        let tooBroad = [home + "/Library", "/Library", "/Applications", "/private", "/Users/Shared"]
        if tooBroad.contains(where: { isSameOrInside(r, normalize($0)) }) {
            return "That folder is too broad to scan as a project root."
        }
        if systemProtectedPrefixes.contains(where: { isSameOrInside(r, normalize($0)) }) {
            return "That folder is protected and cannot be a project root."
        }
        if isSymlink(r) { return "Symbolic links cannot be project roots." }
        return "That folder cannot be used as a project root."
    }

    /// A folder the user explicitly picked (e.g. a Duplicates scan folder)
    /// may act as a removal root for that plan — but never "/", the home
    /// folder, anything in ~/Library, a top-level system folder, or a
    /// system-protected area.
    static func isAcceptableExtraRoot(_ root: String) -> Bool {
        let r = normalize(root)
        guard r.hasPrefix("/"), !r.contains(".."), !r.contains("\0"), !hasDotOrEmptySegment(r),
              r.split(separator: "/").count >= 2,
              pathKey(r) != pathKey(home) else { return false }
        let tooBroad = [home + "/Library", "/Library", "/Applications", "/private", "/Users/Shared"]
        for prefix in tooBroad + systemProtectedPrefixes where isSameOrInside(r, normalize(prefix)) {
            return false
        }
        if isSymlink(r) { return false }
        if let resolved = resolvedPathIfPresent(r) {
            // /var is a symlink to /private/var, and /private/var/folders is
            // an allowed cleanup root, so a resolved /private path is fine
            // unless it lands in a system-protected area.
            for prefix in systemProtectedPrefixes where isSameOrInside(resolved, normalize(prefix)) {
                return false
            }
        }
        return true
    }

    /// True when `path` exists, including a broken symlink.
    static func itemExists(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    static func isSymlink(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    // MARK: - Path comparison
    //
    // Fail closed both ways. Rules that PROTECT (system areas, user data,
    // the whitelist, too-broad picks) compare case- and
    // normalization-insensitively, because APFS treats ".../documents" and
    // ".../Documents" as the same folder. Rules that GRANT permission
    // (allowed roots, unlocked folders) match exactly, so an odd-case
    // spelling never unlocks anything.

    /// Comparison key for protective rules.
    static func pathKey(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// `p` equals `root` or sits inside it. Both must be normalized.
    static func isSameOrInside(_ p: String, _ root: String) -> Bool {
        let a = pathKey(p), r = pathKey(root)
        return a == r || a.hasPrefix(r + "/")
    }

    /// `p` sits strictly inside `root`. Both must be normalized.
    static func isStrictlyInside(_ p: String, _ root: String) -> Bool {
        let a = pathKey(p), r = pathKey(root)
        return a.hasPrefix(r + "/") && a.count > r.count + 1
    }

    /// Exact (case-sensitive) strict containment, for permission rules.
    static func isStrictlyInsideExact(_ p: String, _ root: String) -> Bool {
        p.hasPrefix(root + "/") && p.count > root.count + 1
    }

    /// True when a folder *between* `root` and the item is a symbolic link,
    /// or when the root itself is a link. The item itself may be a link
    /// (trashing a link removes only the link). A missing component ends
    /// the check; any other lstat error fails closed.
    static func traversesSymlink(_ p: String, below root: String) -> Bool {
        var rootStat = stat()
        if lstat(root, &rootStat) == 0 {
            if (rootStat.st_mode & S_IFMT) == S_IFLNK { return true }
        } else if errno != ENOENT {
            return true
        }

        let parts = p.split(separator: "/").map(String.init)
        let rootDepth = root.split(separator: "/").count
        guard parts.count > rootDepth + 1 else { return false }
        var current = "/" + parts[0..<rootDepth].joined(separator: "/")
        for part in parts[rootDepth..<(parts.count - 1)] {
            current += "/" + part
            var st = stat()
            guard lstat(current, &st) == 0 else { return errno != ENOENT }
            if (st.st_mode & S_IFMT) == S_IFLNK { return true }
        }
        return false
    }

    /// A "." or empty segment ("/Applications/./Utilities", "a//b"). The file
    /// system skips them, but the prefix checks above compare text, so
    /// ".../Application Support/./MobileSync" would not look like it is inside
    /// MobileSync. Such a path is refused rather than rewritten.
    static func hasDotOrEmptySegment(_ p: String) -> Bool {
        p.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
            .contains { $0 == "." || $0.isEmpty }
    }

    static func normalize(_ path: String) -> String {
        var p = (path as NSString).expandingTildeInPath
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    // MARK: - Internals

    private static func isHomeApplicationsRoot(_ root: String) -> Bool {
        pathKey(root) == pathKey(home + "/Applications")
    }

    /// ~/Applications itself stays unremovable. Inside it, only an `.app`
    /// bundle (or something inside one) may go, including one vendor folder
    /// deep, matching `/Applications/Vendor/Vendor.app`.
    private static func isAllowedHomeApplicationsPath(_ p: String) -> Bool {
        let root = normalize(home + "/Applications")
        guard isStrictlyInsideExact(p, root) else { return false }
        let rest = String(p.dropFirst(root.count + 1))
        let parts = rest.split(separator: "/").map(String.init)
        if parts.first?.hasSuffix(".app") == true { return true }
        if parts.count >= 2 && parts[1].hasSuffix(".app") { return true }
        return false
    }

    /// True when `path` is a folder that holds a media library package at any
    /// depth. Enumerates without following symlinks or entering packages.
    /// Stops at the first match. A folder too big or too deep to check
    /// fully fails closed so a buried library cannot slip through.
    private static func directoryContainsLibraryPackage(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return false }

        let root = URL(fileURLWithPath: path, isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsPackageDescendants]
        ) else { return false }

        var entries = 0
        for case let url as URL in enumerator {
            entries += 1
            if entries > 200_000 { return true }
            let lower = url.lastPathComponent.lowercased()
            if libraryPackageMarkers.contains(where: { lower.hasSuffix($0) }) {
                return true
            }
            if enumerator.level >= 12,
               (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                return true
            }
        }
        return false
    }

    private static func resolvedPathIfPresent(_ path: String) -> String? {
        guard let resolved = path.withCString({ realpath($0, nil) }) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private static func pathForms(_ path: String) -> [String] {
        let n = normalize(path)
        if let resolved = resolvedPathIfPresent(n), pathKey(resolved) != pathKey(n) {
            return [n, resolved]
        }
        return [n]
    }

    private static func whitelistMatches(_ path: String, _ compare: (String, String) -> Bool) -> Bool {
        let candidates = pathForms(path)
        return whitelist.contains { entry in
            let roots = pathForms(entry)
            return candidates.contains { candidate in
                roots.contains { compare(candidate, $0) }
            }
        }
    }
}
