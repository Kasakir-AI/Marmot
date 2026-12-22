import SwiftUI

/// Operation history — every applied change and every dry run, from the
/// append-only JSONL log. Entries are grouped by the plan run that wrote them.
struct HistoryView: View {

    @State private var entries: [LogEntry] = []
    @State private var filter: Filter = .all
    @State private var query = ""
    @State private var message: String?
    @State private var restoredIDs: Set<UUID> = []
    @State private var pendingRestore: HistoryRun?

    enum Filter: String, CaseIterable {
        case all = "All"
        case applied = "Applied"
        case dryRuns = "Dry Runs"
    }

    var filtered: [LogEntry] {
        let base: [LogEntry]
        switch filter {
        case .all: base = entries
        case .applied: base = entries.filter { !$0.dryRun }
        case .dryRuns: base = entries.filter { $0.dryRun }
        }
        return base.filter { HistoryGrouping.matches($0, query: query) }
    }

    var runs: [HistoryRun] {
        HistoryGrouping.runs(from: filtered)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let message {
                Label(message, systemImage: "arrow.uturn.backward.circle")
                    .font(.callout)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.12))
            }
            if runs.isEmpty {
                EmptyState(icon: "clock.arrow.circlepath",
                           title: query.isEmpty ? "No history yet" : "No matches",
                           message: query.isEmpty
                            ? "Every change Marmot applies — and every dry run — is recorded here."
                            : "Nothing in History matches that search.")
            } else {
                List {
                    ForEach(runs) { run in
                        Section {
                            ForEach(run.entries) { entry in
                                entryRow(entry)
                            }
                        } header: {
                            runHeader(run)
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .searchable(text: $query, prompt: "Search path or source")
        .toolbar {
            ToolbarItemGroup {
                Picker("Filter", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                Button {
                    entries = OperationLog.shared.readAll()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .onAppear { entries = OperationLog.shared.readAll() }
        .navigationSubtitle("\(entries.count) recorded operations")
        .confirmationDialog(
            "Restore this clean?",
            isPresented: Binding(
                get: { pendingRestore != nil },
                set: { if !$0 { pendingRestore = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Restore") {
                if let run = pendingRestore { restoreRun(run) }
                pendingRestore = nil
            }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: {
            Text("Moves every restorable item from this run back out of the Trash.")
        }
    }

    private func runHeader(_ run: HistoryRun) -> some View {
        HStack {
            Text(run.source)
            if run.dryRun { Badge(text: "dry run", color: .blue) }
            Text(run.date.formatted(date: .abbreviated, time: .shortened))
                .foregroundStyle(.secondary)
            Spacer()
            let restorable = run.restorable.filter { !restoredIDs.contains($0.id) }
            if !restorable.isEmpty {
                Button("Restore this clean") { pendingRestore = run }
                    .controlSize(.small)
            }
        }
        .font(.caption.weight(.semibold))
    }

    private func entryRow(_ entry: LogEntry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.target)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    Text(entry.action).font(.caption).foregroundStyle(.secondary)
                    Text(entry.outcome)
                        .font(.caption)
                        .foregroundStyle(entry.outcome.hasPrefix("Failed") ? .red
                                         : (entry.outcome == ItemOutcome.cancelled.rawValue ? .orange : .secondary))
                    if entry.sizeBytes > 0 {
                        Text(ByteFormat.string(entry.sizeBytes))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            if isRestorable(entry) {
                Button("Restore") { restore(entry) }
                    .controlSize(.small)
                    .help("Moves the item from the Trash back to its original location.")
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: Restore

    private func isRestorable(_ entry: LogEntry) -> Bool {
        entry.trashedTo != nil
            && !entry.dryRun
            && entry.outcome == ItemOutcome.done.rawValue
            && entry.action == ChangeAction.moveToTrash.rawValue
            && !restoredIDs.contains(entry.id)
    }

    private func restore(_ entry: LogEntry) {
        guard let from = entry.trashedTo else { return }
        if let failure = TrashRestore.restore(target: entry.target, from: from) {
            message = failure
        } else {
            restoredIDs.insert(entry.id)
            message = "Restored \((entry.target as NSString).lastPathComponent) to its original location."
        }
    }

    private func restoreRun(_ run: HistoryRun) {
        var restored = 0
        var failed = 0
        for entry in run.restorable where !restoredIDs.contains(entry.id) {
            guard let from = entry.trashedTo else { continue }
            if TrashRestore.restore(target: entry.target, from: from) == nil {
                restoredIDs.insert(entry.id)
                restored += 1
            } else {
                failed += 1
            }
        }
        message = "Restored \(restored) item\(restored == 1 ? "" : "s")"
            + (failed > 0 ? ", \(failed) failed." : ".")
    }
}
