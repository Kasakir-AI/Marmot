import Foundation
import Darwin

struct StartupItem: Identifiable {
    enum Kind: String, CaseIterable {
        case loginItem = "Login Items"
        case userAgent = "Launch Agents (yours)"
        case systemAgent = "Launch Agents (all users)"
        case systemDaemon = "Launch Daemons (system)"
    }

    let id: String
    let kind: Kind
    let name: String
    let detail: String       // program path, or a hint for login items
    let plistPath: String?   // nil for login items
    let runAtLoad: Bool
    let keepAlive: Bool
    /// True when launchd has this label disabled. Login items stay false.
    var isDisabled: Bool = false
}

enum LoginItemsRead {
    case items([StartupItem])
    case automationDenied
}

/// Lists everything that starts automatically: login items plus third-party
/// launch agents and daemons. Removal goes through ChangePlans like all else.
enum StartupEngine {

    static func all() -> [StartupItem] {
        let login: [StartupItem]
        switch readLoginItems() {
        case .items(let items): login = items
        case .automationDenied: login = []
        }
        return login
            + agents(in: SafetyRules.home + "/Library/LaunchAgents", kind: .userAgent)
            + agents(in: "/Library/LaunchAgents", kind: .systemAgent)
            + agents(in: "/Library/LaunchDaemons", kind: .systemDaemon)
    }

    /// Login items via System Events (triggers the one-time Automation prompt).
    static func readLoginItems() -> LoginItemsRead {
        if Permissions.systemEventsAutomation == false { return .automationDenied }
        let script = "tell application \"System Events\" to get the name of every login item"
        let out = Shell.run("/usr/bin/osascript", ["-e", script], timeout: 15)
        if !out.succeeded {
            if out.stderr.contains("-1743") || Permissions.systemEventsAutomation == false {
                return .automationDenied
            }
            return .items([])
        }
        let list = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !list.isEmpty else { return .items([]) }
        return .items(list.components(separatedBy: ", ").map { name in
            StartupItem(id: "login:" + name,
                        kind: .loginItem,
                        name: name,
                        detail: "Opens at login (System Settings → General → Login Items)",
                        plistPath: nil,
                        runAtLoad: true,
                        keepAlive: false)
        })
    }

    static func loginItems() -> [StartupItem] {
        switch readLoginItems() {
        case .items(let items): return items
        case .automationDenied: return []
        }
    }

    static func agents(in dir: String, kind: StartupItem.Kind) -> [StartupItem] {
        let disabled = disabledLabels(for: kind)
        return CleanupScanner.children(of: dir)
            .filter { $0.hasSuffix(".plist") }
            .compactMap { path in
                let fileName = (path as NSString).lastPathComponent
                // Third-party only in system locations.
                if kind != .userAgent && fileName.lowercased().hasPrefix("com.apple.") { return nil }

                var label = (fileName as NSString).deletingPathExtension
                var program = ""
                var runAtLoad = false
                var keepAlive = false
                if let data = FileManager.default.contents(atPath: path),
                   let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                    label = (plist["Label"] as? String) ?? label
                    program = (plist["Program"] as? String)
                        ?? (plist["ProgramArguments"] as? [String])?.first
                        ?? ""
                    runAtLoad = (plist["RunAtLoad"] as? Bool) ?? false
                    if let value = plist["KeepAlive"] {
                        keepAlive = (value as? Bool) ?? true // dict forms mean "conditionally alive"
                    }
                }
                return StartupItem(id: path,
                                   kind: kind,
                                   name: label,
                                   detail: program.isEmpty ? path : program,
                                   plistPath: path,
                                   runAtLoad: runAtLoad,
                                   keepAlive: keepAlive,
                                   isDisabled: disabled.contains(label))
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Admin command that stops a system launch agent/daemon and moves its
    /// plist into the user's Trash (recoverable). The Trash path is spelled
    /// out rather than "$HOME", which isn't reliable under admin privileges,
    /// and a name already in the Trash gets a unique suffix instead of being
    /// overwritten.
    static func systemItemRemovalCommand(for path: String) -> String {
        let name = (path as NSString).lastPathComponent
        let trash = SafetyRules.home + "/.Trash"
        let dest = trash + "/" + name
        let uid = getuid()
        let gid = getgid()
        let ext = (name as NSString).pathExtension
        // Collision handling happens at run time: a name taken between preview
        // and execution still gets a unique Trash entry, and `mv -n` never
        // overwrites. `[ -L ]` catches broken symlinks that `[ -e ]` misses.
        // `chown -h` changes the Trash entry itself, never a symlink target.
        return "launchctl bootout system \(Shell.quoted(path)) 2>/dev/null; "
            + "dest=\(Shell.quoted(dest)); "
            + "if [ -e \"$dest\" ] || [ -L \"$dest\" ]; then dest=\(Shell.quoted(trash + "/" + (name as NSString).deletingPathExtension))"
            + ".$(date +%s).$$"
            + (ext.isEmpty ? "" : Shell.quoted("." + ext))
            + "; fi; "
            + "mv -n \(Shell.quoted(path)) \"$dest\" && [ ! -e \(Shell.quoted(path)) ] && [ ! -L \(Shell.quoted(path)) ] && chown -h \(uid):\(gid) \"$dest\""
    }

    static func removalPlan(for item: StartupItem) -> ChangePlan {
        var items: [ChangeItem] = []
        switch item.kind {
        case .loginItem:
            items.append(ChangeItem(
                target: Shell.osascriptCommand(script: Shell.deleteLoginItemScript, arguments: [item.name]),
                action: .runCommand,
                risk: .low,
                note: "Removes the login item entry only — the app itself stays installed.",
                group: item.kind.rawValue))

        case .userAgent:
            guard let path = item.plistPath else { break }
            items.append(ChangeItem(
                target: "launchctl bootout gui/$UID \(Shell.quoted(path)) 2>/dev/null; true",
                action: .runCommand,
                risk: .low,
                note: "Stops the agent if it is currently running.",
                group: item.kind.rawValue))
            items.append(ChangeItem(
                target: path,
                action: .moveToTrash,
                sizeBytes: FileSizer.size(of: path),
                risk: .low,
                note: "The agent's launchd configuration file (recoverable from Trash). The app it belongs to is not deleted.",
                group: item.kind.rawValue))

        case .systemAgent, .systemDaemon:
            guard let path = item.plistPath else { break }
            items.append(ChangeItem(
                target: systemItemRemovalCommand(for: path),
                action: .runAdminCommand,
                risk: .medium,
                note: "Stops the item and moves its configuration to your Trash (recoverable). The app it belongs to is not deleted.",
                group: item.kind.rawValue))
        }
        return ChangePlan(title: "Remove \(item.name) from startup",
                          source: "Startup Items",
                          items: items)
    }

    /// gui/<uid> for launch agents, system for daemons.
    static func launchDomain(for kind: StartupItem.Kind, uid: uid_t = getuid()) -> String? {
        switch kind {
        case .loginItem: return nil
        case .userAgent, .systemAgent: return "gui/\(uid)"
        case .systemDaemon: return "system"
        }
    }

    static func disableCommands(for item: StartupItem, uid: uid_t = getuid()) -> [String] {
        guard let path = item.plistPath, let domain = launchDomain(for: item.kind, uid: uid) else { return [] }
        return [
            "launchctl bootout \(domain) \(Shell.quoted(path)) 2>/dev/null; true",
            "launchctl disable \(Shell.quoted("\(domain)/\(item.name)"))"
        ]
    }

    static func enableCommands(for item: StartupItem, uid: uid_t = getuid()) -> [String] {
        guard let path = item.plistPath, let domain = launchDomain(for: item.kind, uid: uid) else { return [] }
        return [
            "launchctl enable \(Shell.quoted("\(domain)/\(item.name)"))",
            "launchctl bootstrap \(domain) \(Shell.quoted(path))"
        ]
    }

    static func disablePlan(for item: StartupItem) -> ChangePlan {
        commandPlan(for: item, title: "Disable \(item.name)", commands: disableCommands(for: item),
                    note: "Stops the item and keeps it from loading. The configuration file stays in place.")
    }

    static func enablePlan(for item: StartupItem) -> ChangePlan {
        commandPlan(for: item, title: "Enable \(item.name)", commands: enableCommands(for: item),
                    note: "Allows the item to load again and starts it.")
    }

    private static func commandPlan(for item: StartupItem, title: String,
                                    commands: [String], note: String) -> ChangePlan {
        let admin = item.kind == .systemAgent || item.kind == .systemDaemon
        let items = commands.map { command in
            ChangeItem(target: command,
                       action: admin ? .runAdminCommand : .runCommand,
                       risk: admin ? .medium : .low,
                       note: note,
                       group: item.kind.rawValue)
        }
        return ChangePlan(title: title, source: "Startup Items", items: items)
    }

    /// Labels launchd currently has disabled in this item's domain.
    static func disabledLabels(for kind: StartupItem.Kind, uid: uid_t = getuid()) -> Set<String> {
        guard let domain = launchDomain(for: kind, uid: uid) else { return [] }
        let out = Shell.run("/bin/launchctl", ["print-disabled", domain], timeout: 10)
        guard out.succeeded else { return [] }
        return parseDisabledLabels(out.stdout)
    }

    /// Parses `launchctl print-disabled` output: `"label" => true` or `disabled`.
    static func parseDisabledLabels(_ text: String) -> Set<String> {
        var labels = Set<String>()
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.contains("=>") else { continue }
            let parts = trimmed.components(separatedBy: "=>")
            guard parts.count == 2 else { continue }
            let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: ";"))
            guard value == "true" || value == "disabled" else { continue }
            let raw = parts[0].trimmingCharacters(in: .whitespaces)
            let label = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if !label.isEmpty { labels.insert(label) }
        }
        return labels
    }
}
