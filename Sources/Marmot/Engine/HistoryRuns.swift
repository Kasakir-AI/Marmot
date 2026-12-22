import Foundation

/// One applied plan (or dry run) in History. Newer logs carry a run id;
/// older lines group by source and timestamp so existing files still cluster.
struct HistoryRun: Identifiable {
    let id: String
    let source: String
    let date: Date
    let dryRun: Bool
    let entries: [LogEntry]

    var restorable: [LogEntry] {
        entries.filter {
            $0.trashedTo != nil
                && !$0.dryRun
                && $0.outcome == ItemOutcome.done.rawValue
                && $0.action == ChangeAction.moveToTrash.rawValue
        }
    }
}

enum HistoryGrouping {

    /// Newest run first. Entries inside a run keep the order they were logged.
    static func runs(from entries: [LogEntry]) -> [HistoryRun] {
        var order: [String] = []
        var buckets: [String: [LogEntry]] = [:]
        // readAll() is newest-first; reverse so a run lists items as they ran.
        for entry in entries.reversed() {
            let key = groupKey(for: entry)
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(entry)
        }
        return order.reversed().compactMap { key in
            guard let items = buckets[key], let first = items.first else { return nil }
            return HistoryRun(id: key, source: first.source, date: first.date,
                              dryRun: first.dryRun, entries: items)
        }
    }

    static func groupKey(for entry: LogEntry) -> String {
        if let runID = entry.runID, !runID.isEmpty { return "run:" + runID }
        let stamp = ISO8601DateFormatter().string(from: entry.date)
        return "legacy:\(entry.source)|\(stamp)|\(entry.dryRun)"
    }

    static func matches(_ entry: LogEntry, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        return entry.target.localizedCaseInsensitiveContains(q)
            || entry.source.localizedCaseInsensitiveContains(q)
    }
}
