import SwiftUI
import AppKit

/// The heart of Marmot: every destructive operation passes through this sheet.
/// It shows exactly what will change, lets the user deselect items, run a
/// dry run, and only then apply — with live progress and a results report.
struct PlanPreviewView: View {

    enum Phase {
        case reviewing
        case running(progress: Double, current: String)
        case finished(ExecutionResult)
    }

    @State var plan: ChangePlan
    var allowPurgeRoots = false
    var allowUserFiles = false
    /// Folders the user explicitly picked for this plan (Duplicates scan
    /// folders). SafetyRules still filters out anything too broad.
    var extraRoots: [String] = []
    var onDismiss: (ExecutionResult?) -> Void

    @State private var phase: Phase = .reviewing
    @State private var confirmApply = false
    @State private var runTask: Task<Void, Never>?
    @AppStorage(Prefs.defaultDryRun) private var defaultDryRun = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch phase {
            case .reviewing:
                reviewBody
            case .running(let progress, let current):
                runningBody(progress: progress, current: current)
            case .finished(let result):
                ResultsView(result: result)
            }
            Divider()
            footer
        }
        .frame(width: 720, height: 560)
        .confirmationDialog(
            "Apply \(plan.title)?",
            isPresented: $confirmApply,
            titleVisibility: .visible
        ) {
            // The Settings toggle controls which action leads: cautious users
            // get the dry run offered first.
            if defaultDryRun {
                Button("Run as Dry Run First") { run(dryRun: true) }
                Button("Apply — \(plan.summary)", role: .destructive) { run(dryRun: false) }
            } else {
                Button("Apply — \(plan.summary)", role: .destructive) { run(dryRun: false) }
                Button("Run as Dry Run Instead") { run(dryRun: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(applyWarning)
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(plan.title, systemImage: "list.bullet.clipboard")
                    .font(.title3.weight(.semibold))
                Spacer()
                if case .reviewing = phase {
                    Text(plan.summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            if case .reviewing = phase, plan.selectedSize > 0 {
                ProportionBar(shares: groupShares)
            }
        }
        .padding()
    }

    private var groupShares: [GroupShare] {
        let grouped = Dictionary(grouping: plan.selectedItems, by: \.group)
        return grouped
            .map { (name: $0.key, bytes: $0.value.reduce(Int64(0)) { $0 + $1.sizeBytes }) }
            .sorted { $0.bytes > $1.bytes }
            .enumerated()
            .map { GroupShare(name: $1.name, bytes: $1.bytes, color: Palette.color(for: $0)) }
    }

    // MARK: Review list

    /// Warn BEFORE applying when items sit in app containers macOS protects
    /// without Full Disk Access — instead of failing after with raw errors.
    private var needsFullDiskAccessWarning: Bool {
        !Permissions.hasFullDiskAccess
            && Permissions.planTouchesProtectedContainers(plan.items)
    }

    private var fdaBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.shield")
                .foregroundStyle(.orange)
            Text("Some items live in app containers that macOS protects. "
                + "Grant Marmot Full Disk Access, relaunch Marmot, and re-run for a clean sweep.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Open Settings") { Permissions.openFullDiskAccessSettings() }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.10))
    }

    private var reviewBody: some View {
        VStack(spacing: 0) {
            if needsFullDiskAccessWarning {
                fdaBanner
            }
            reviewList
        }
    }

    private var reviewList: some View {
        List {
            ForEach(plan.groups, id: \.self) { group in
                Section(header: groupHeader(group)) {
                    ForEach(itemIndices(in: group), id: \.self) { index in
                        itemRow(index: index)
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private func itemIndices(in group: String) -> [Int] {
        plan.items.indices.filter { plan.items[$0].group == group }
    }

    private func groupHeader(_ group: String) -> some View {
        let items = plan.items.filter { $0.group == group }
        let size = items.reduce(Int64(0)) { $0 + $1.sizeBytes }
        return HStack {
            Text(group)
            Spacer()
            Text("\(items.count) items · \(ByteFormat.string(size))")
                .foregroundStyle(.secondary)
        }
        .font(.caption.weight(.semibold))
    }

    private func itemRow(index: Int) -> some View {
        let item = plan.items[index]
        return HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: Binding(
                get: { plan.items[index].isSelected },
                set: { plan.items[index].isSelected = $0 }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .accessibilityLabel(item.displayName)
            // Quitting the app and the Time Capsule backup are what make the
            // rest of the plan safe, so they can't be switched off here.
            .disabled(PlanGroup.prerequisites.contains(item.group))
            .help(requiredTip(for: item))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Image(systemName: iconName(for: item))
                        .foregroundStyle(.secondary)
                        .font(.caption)
                    Text(item.displayName)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Badge(risk: item.risk)
                    if item.action == .runAdminCommand {
                        Badge(text: "admin", color: .purple)
                    }
                }
                if !item.note.isEmpty {
                    Text(item.note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let warning = protectionWarning(for: item) {
                    Label(warning, systemImage: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
                Text(item.target)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer()
            if item.sizeBytes > 0 {
                Text(ByteFormat.string(item.sizeBytes))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .opacity(item.isSelected ? 1 : 0.45)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(item.displayName), \(item.risk.label) risk"
                + (item.sizeBytes > 0 ? ", \(ByteFormat.string(item.sizeBytes))" : "")
                + (item.isSelected ? ", selected" : ", not selected"))
        .contextMenu {
            if item.action == .moveToTrash || item.action == .deletePermanently {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.selectFile(item.target, inFileViewerRootedAtPath: "")
                }
                Button("Never Touch This (Add to Protected Paths)") {
                    var list = SafetyRules.whitelist
                    if !list.contains(item.target) {
                        list.append(item.target)
                        SafetyRules.whitelist = list
                    }
                    plan.items[index].isSelected = false
                }
            }
        }
    }

    private func requiredTip(for item: ChangeItem) -> String {
        PlanGroup.prerequisites.contains(item.group)
            ? "Required: the rest of the plan only runs after this step succeeds."
            : ""
    }

    /// Protected-path conflicts are shown before applying, not discovered
    /// after: the executor will skip these items whatever their checkbox says.
    private func protectionWarning(for item: ChangeItem) -> String? {
        guard item.action == .moveToTrash || item.action == .deletePermanently else { return nil }
        if SafetyRules.isWhitelisted(item.target) {
            return "Protected path. It will be skipped."
        }
        if let inner = SafetyRules.whitelistedDescendant(of: item.target) {
            return "Contains a protected path (\((inner as NSString).lastPathComponent)). It will be skipped."
        }
        return nil
    }

    private func iconName(for item: ChangeItem) -> String {
        switch item.action {
        case .moveToTrash: return "trash"
        case .deletePermanently: return "xmark.bin"
        case .runCommand, .runAdminCommand: return "terminal"
        }
    }

    // MARK: Running

    private func runningBody(progress: Double, current: String) -> some View {
        VStack(spacing: 14) {
            Spacer()
            ProgressView(value: progress)
                .frame(width: 380)
            Text(current)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 420)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            switch phase {
            case .reviewing:
                Button("Select All") { setAll(true) }
                Button("Select None") { setAll(false) }
                Spacer()
                Text("Selected: \(ByteFormat.string(plan.selectedSize))")
                    .font(.callout.weight(.medium).monospacedDigit())
                Button {
                    run(dryRun: true)
                } label: {
                    Label("Dry Run", systemImage: "eye")
                }
                .help("Simulates the plan. Nothing on disk is touched; results show what would happen.")
                Button {
                    confirmApply = true
                } label: {
                    Label("Apply", systemImage: "checkmark.circle.fill")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(plan.selectedItems.isEmpty)
                Button("Cancel") { dismiss(); onDismiss(nil) }

            case .running:
                Spacer()
                Text("Working…").foregroundStyle(.secondary)
                Button("Cancel") { runTask?.cancel() }
                Spacer()

            case .finished(let result):
                if result.dryRun {
                    Label("Dry run — nothing was changed", systemImage: "eye")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !result.failures.isEmpty {
                        Button("Retry failed items") { retryFailed(result) }
                    }
                    Button("Back to Review") { phase = .reviewing }
                    Button {
                        confirmApply = true
                    } label: {
                        Label("Apply for Real", systemImage: "checkmark.circle.fill")
                    }
                    Button("Close") { dismiss(); onDismiss(result) }
                } else {
                    if !result.failures.isEmpty {
                        Button("Retry failed items") { retryFailed(result) }
                    }
                    Spacer()
                    Button("Done") {
                        // Let the main window show the freed-space toast
                        // (with Undo) once the sheet is out of the way.
                        if result.removedBytes > 0 {
                            NotificationCenter.default.post(
                                name: .marmotPlanApplied, object: nil,
                                userInfo: ["result": result])
                        }
                        dismiss()
                        onDismiss(result)
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding()
    }

    private var applyWarning: String {
        let trash = plan.selectedItems.filter { $0.action == .moveToTrash }
        let perm = plan.selectedItems.filter { $0.action == .deletePermanently }
        let cmds = plan.selectedItems.filter { $0.action == .runCommand || $0.action == .runAdminCommand }
        var lines: [String] = []
        if !trash.isEmpty { lines.append("\(trash.count) items move to Trash (recoverable).") }
        if !perm.isEmpty { lines.append("\(perm.count) items are deleted permanently.") }
        if !cmds.isEmpty { lines.append("\(cmds.count) commands run\(cmds.contains { $0.action == .runAdminCommand } ? ", some with admin privileges" : "").") }
        if plan.highestRisk == .high { lines.append("⚠ This plan contains high-risk items.") }
        return lines.joined(separator: "\n")
    }

    private func setAll(_ value: Bool) {
        for i in plan.items.indices {
            if value && plan.items[i].risk == .high { continue }
            if PlanGroup.prerequisites.contains(plan.items[i].group) { continue }
            plan.items[i].isSelected = value
        }
    }

    private func retryFailed(_ result: ExecutionResult) {
        plan = result.failedItemsPlan(source: plan.source)
        phase = .reviewing
    }

    private func run(dryRun: Bool) {
        phase = .running(progress: 0, current: "Starting…")
        let planCopy = plan
        let purge = allowPurgeRoots
        let userFiles = allowUserFiles
        let extras = extraRoots
        runTask = Task {
            let result = await PlanExecutor.execute(planCopy, dryRun: dryRun,
                                                    allowPurgeRoots: purge,
                                                    allowUserFiles: userFiles,
                                                    extraRoots: extras) { progress, name in
                Task { @MainActor in
                    phase = .running(progress: progress, current: name)
                }
            }
            await MainActor.run {
                phase = .finished(result)
            }
        }
    }
}

// MARK: - Results report

struct ResultsView: View {
    let result: ExecutionResult

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 24) {
                if result.dryRun {
                    summaryStat(icon: "eye", color: .blue, title: "Would remove",
                                value: ByteFormat.string(result.wouldFreeBytes))
                } else {
                    // Trash moves and deletions are shown apart: only the
                    // second is free disk space right now.
                    if result.trashedBytes > 0 || result.deletedBytes == 0 {
                        summaryStat(icon: "trash.fill", color: .green,
                                    title: "Moved to Trash (freed when emptied)",
                                    value: ByteFormat.string(result.trashedBytes))
                    }
                    if result.deletedBytes > 0 {
                        summaryStat(icon: "checkmark.seal.fill", color: .green,
                                    title: "Deleted (space freed)",
                                    value: ByteFormat.string(result.deletedBytes))
                    }
                }
                summaryStat(icon: "list.bullet", color: .secondary,
                            title: "Items processed", value: "\(result.results.count)")
                if !result.failures.isEmpty {
                    summaryStat(icon: "exclamationmark.triangle.fill", color: .orange,
                                title: "Failures", value: "\(result.failures.count)")
                }
            }
            .padding()

            if result.failures.contains(where: { $0.detail.contains(Permissions.appManagementHint) }) {
                appManagementBanner
            }

            List(result.results) { r in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: r.outcome.icon)
                        .foregroundStyle(r.outcome.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.item.displayName)
                            .font(.callout)
                            .lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 6) {
                            Text(r.outcome.rawValue).font(.caption).foregroundStyle(.secondary)
                            if r.outcome == .done && r.item.action == .moveToTrash {
                                // Say up front which items Undo/History can bring back.
                                Label(r.trashedTo != nil ? "Undo available" : "No Undo",
                                      systemImage: r.trashedTo != nil ? "arrow.uturn.backward" : "nosign")
                                    .font(.caption2)
                                    .foregroundStyle(r.trashedTo != nil ? Color.blue : Color.orange)
                            }
                            if !r.detail.isEmpty {
                                Text("— " + r.detail)
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    Spacer()
                    if r.item.sizeBytes > 0 {
                        Text(ByteFormat.string(r.item.sizeBytes))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func summaryStat(icon: String, color: Color, title: String, value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(color).font(.title3)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.headline.monospacedDigit())
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var appManagementBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.shield")
                .foregroundStyle(.orange)
            Text("macOS stopped Marmot from removing an app. Turn on Marmot under App Management, "
                + "quit and reopen Marmot, and run the uninstall again.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Open Settings") { Permissions.openAppManagementSettings() }
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.10))
    }

}
