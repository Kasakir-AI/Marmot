import SwiftUI
import AppKit

/// Live permission rows used by Settings and Onboarding.
struct PermissionsChecklist: View {

    @State private var fda = Permissions.hasFullDiskAccess
    @State private var finder = Permissions.finderAutomation
    @State private var systemEvents = Permissions.systemEventsAutomation
    @State private var notifications: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row(title: "Full Disk Access",
                status: fda ? "Granted" : "Not granted",
                ok: fda,
                hint: "Quit and reopen Marmot after changing this.",
                open: Permissions.openFullDiskAccessSettings)
            row(title: "App Management",
                status: "Check in Settings",
                ok: nil,
                hint: "Needed to uninstall some apps. Quit and reopen Marmot after changing this.",
                open: Permissions.openAppManagementSettings)
            row(title: "Automation (Finder)",
                status: automationLabel(finder),
                ok: finder,
                hint: "Lets Marmot move locked items to the Trash through Finder.",
                open: Permissions.openAutomationSettings)
            row(title: "Automation (System Events)",
                status: automationLabel(systemEvents),
                ok: systemEvents,
                hint: "Lets Marmot read your login items.",
                open: Permissions.openAutomationSettings)
            row(title: "Notifications",
                status: automationLabel(notifications),
                ok: notifications,
                hint: nil,
                open: Permissions.openNotificationSettings)
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func automationLabel(_ value: Bool?) -> String {
        switch value {
        case true: return "Granted"
        case false: return "Denied"
        case nil: return "Not asked yet"
        }
    }

    private func row(title: String, status: String, ok: Bool?, hint: String?,
                     open: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok == true ? "checkmark.circle.fill"
                  : (ok == false ? "xmark.circle" : "circle.dashed"))
                .foregroundStyle(ok == true ? .green : (ok == false ? .orange : .secondary))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(status).font(.caption).foregroundStyle(.secondary)
                if let hint {
                    Text(hint).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            Spacer()
            Button("Open Settings", action: open)
                .controlSize(.small)
        }
    }

    private func refresh() {
        fda = Permissions.hasFullDiskAccess
        finder = Permissions.finderAutomation
        systemEvents = Permissions.systemEventsAutomation
        Task { notifications = await Permissions.notificationStatus() }
    }
}
