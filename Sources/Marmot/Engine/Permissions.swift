import Foundation
import AppKit
import ApplicationServices
import Darwin
import UserNotifications

/// Best-effort permission probes. macOS offers no query API for TCC grants,
/// so we test readability of a file that is only readable with the grant.
enum Permissions {

    /// Full Disk Access: the TCC database itself is unreadable without it.
    static var hasFullDiskAccess: Bool {
        let probe = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        let fd = open(probe, O_RDONLY)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    static func openFullDiskAccessSettings() {
        guard let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }

    /// App Management: macOS blocks one app from changing or deleting another app
    /// without it. There is no probe for it; a refused move of an .app bundle is the signal.
    static let appManagementHint = "Needs App Management. Turn on Marmot in System Settings → "
        + "Privacy & Security → App Management, quit and reopen Marmot, and re-run."

    /// Nil because App Management has no query API.
    static var hasAppManagement: Bool? { nil }

    static func openAppManagementSettings() {
        guard let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Automation grant for one target app. Does not prompt.
    /// `true` allowed, `false` denied, `nil` not yet decided or unknown.
    static func automationStatus(bundleIdentifier: String) -> Bool? {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleIdentifier)
        let status = AEDeterminePermissionToAutomateTarget(
            target.aeDesc, typeWildCard, typeWildCard, false)
        if status == noErr { return true }
        if status == OSStatus(errAEEventNotPermitted) { return false }
        return nil
    }

    static var finderAutomation: Bool? {
        automationStatus(bundleIdentifier: "com.apple.finder")
    }

    static var systemEventsAutomation: Bool? {
        automationStatus(bundleIdentifier: "com.apple.systemevents")
    }

    static func openAutomationSettings() {
        guard let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }

    static func openNotificationSettings() {
        guard let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.notifications") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Nil when the user has not been asked yet, or when this process is not a bundled app.
    static func notificationStatus() async -> Bool? {
        // UserNotifications requires a bundled app (crashes under `swift run`).
        guard Bundle.main.bundleIdentifier != nil,
              Bundle.main.bundlePath.hasSuffix(".app") else { return nil }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional: return true
        case .denied: return false
        default: return nil
        }
    }

    /// True when any plan item points into an app container — the area most
    /// commonly blocked without Full Disk Access.
    static func planTouchesProtectedContainers(_ items: [ChangeItem]) -> Bool {
        items.contains {
            $0.target.contains("/Library/Containers/")
                || $0.target.contains("/Library/Group Containers/")
        }
    }
}
