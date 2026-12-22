import SwiftUI

/// Startup items manager: login items, launch agents, and daemons — with
/// explanations and plan-previewed removal.
struct StartupItemsView: View {

    @State private var items: [StartupItem] = []
    @State private var loading = false
    @State private var loadedOnce = false
    @State private var loginItemsDenied = false
    @State private var activePlan: ChangePlan?

    var body: some View {
        Group {
            if loading && items.isEmpty {
                LoadingState(text: "Reading startup items…")
            } else if loadedOnce && items.isEmpty {
                EmptyState(icon: "power",
                           title: "Nothing starts automatically",
                           message: "No third-party login items, launch agents, or daemons were found.")
            } else {
                itemList
            }
        }
        .toolbar {
            ToolbarItemGroup {
                if loading { ProgressView().controlSize(.small) }
                Button {
                    load()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(loading)
            }
        }
        .sheet(item: $activePlan) { plan in
            PlanPreviewView(plan: plan) { result in
                activePlan = nil
                if let r = result, !r.dryRun { load() }
            }
        }
        .onAppear { if !loadedOnce { load() } }
        .navigationSubtitle("\(items.count) startup items")
    }

    private var itemList: some View {
        List {
            if loginItemsDenied {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.shield")
                        .foregroundStyle(.orange)
                    Text("Marmot cannot read login items until Automation for System Events is allowed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Settings") { Permissions.openAutomationSettings() }
                        .controlSize(.small)
                }
            }
            Label("Fewer startup items = faster boot and less background load. Removing an entry never deletes the app itself.",
                  systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(StartupItem.Kind.allCases, id: \.self) { kind in
                let kindItems = items.filter { $0.kind == kind }
                if !kindItems.isEmpty {
                    Section(kind.rawValue) {
                        ForEach(kindItems) { item in
                            itemRow(item)
                        }
                    }
                }
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
    }

    private func itemRow(_ item: StartupItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: iconName(item.kind))
                .foregroundStyle(.tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name).font(.headline)
                    if item.keepAlive {
                        Badge(text: "always running", color: .orange)
                    } else if item.runAtLoad {
                        Badge(text: "runs at login", color: .blue)
                    }
                    if item.kind == .systemAgent || item.kind == .systemDaemon {
                        Badge(text: "admin to remove", color: .purple)
                    }
                    if item.isDisabled {
                        Badge(text: "disabled", color: .secondary)
                    }
                }
                Text(item.detail)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if item.kind != .loginItem {
                if item.isDisabled {
                    Button("Enable…") {
                        activePlan = StartupEngine.enablePlan(for: item)
                    }
                } else {
                    Button("Disable…") {
                        activePlan = StartupEngine.disablePlan(for: item)
                    }
                }
            }
            Button("Remove…") {
                activePlan = StartupEngine.removalPlan(for: item)
            }
        }
        .padding(.vertical, 3)
    }

    private func iconName(_ kind: StartupItem.Kind) -> String {
        switch kind {
        case .loginItem: return "person.crop.circle"
        case .userAgent: return "figure.walk"
        case .systemAgent: return "person.3"
        case .systemDaemon: return "gearshape.2"
        }
    }

    private func load() {
        loading = true
        loadedOnce = true
        Task { @MainActor in
            let snapshot = await Task.detached(priority: .userInitiated) { () -> ([StartupItem], Bool) in
                let denied: Bool
                let login: [StartupItem]
                switch StartupEngine.readLoginItems() {
                case .items(let found):
                    login = found
                    denied = false
                case .automationDenied:
                    login = []
                    denied = true
                }
                let rest = StartupEngine.agents(in: SafetyRules.home + "/Library/LaunchAgents", kind: .userAgent)
                    + StartupEngine.agents(in: "/Library/LaunchAgents", kind: .systemAgent)
                    + StartupEngine.agents(in: "/Library/LaunchDaemons", kind: .systemDaemon)
                return (login + rest, denied)
            }.value
            items = snapshot.0
            loginItemsDenied = snapshot.1
            loading = false
        }
    }
}
