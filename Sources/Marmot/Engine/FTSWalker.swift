import Foundation
import Darwin

/// The one correct fts(3) traversal. Every scanner walks the disk through
/// this: FTS_PHYSICAL (symlinks never followed), FTS_NOCHDIR, FTS_XDEV
/// (volume boundaries never crossed).
///
/// The argv array handed to fts_open must remain valid heap memory for the
/// ENTIRE walk — fts reads it lazily during fts_read, not just at open.
/// That requirement once caused a dangling-pointer bug that made every size
/// report zero; it is now satisfied in exactly one place: here.
enum FTSWalker {

    enum DirectoryAction {
        case descend
        case skip
    }

    /// Walks `root` depth-first.
    /// - `directoryPre` fires on entering a directory (root included,
    ///   level 0); return `.skip` to prune it without descending.
    /// - `directoryPost` fires exactly once for every directory whose
    ///   `directoryPre` returned `.descend` — including unreadable ones —
    ///   and never for skipped ones. (Raw fts is less tidy: a skipped
    ///   directory still gets an FTS_DP visit, and an unreadable one gets
    ///   FTS_D then FTS_DNR with no FTS_DP at all. Callers that keep a
    ///   stack of open folders would otherwise pop the wrong one.)
    /// - `file` fires for every regular file with its stat data.
    /// Symlinks, unreadable directories, and stat failures are skipped.
    /// Returns false if the walk couldn't start (unreadable root) so
    /// callers with fallbacks have a signal.
    @discardableResult
    static func walk(
        root: String,
        isCancelled: () -> Bool = { false },
        directoryPre: (String, Int, UnsafeMutablePointer<stat>?) -> DirectoryAction = { _, _, _ in .descend },
        directoryPost: (String, Int) -> Void = { _, _ in },
        file: (String, Int, UnsafeMutablePointer<stat>) -> Void
    ) -> Bool {
        guard let dup = strdup(root) else { return false }
        let argv = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>.allocate(capacity: 2)
        argv[0] = dup
        argv[1] = nil
        defer {
            free(dup)
            argv.deallocate()
        }
        guard let fts = fts_open(argv, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return false }
        defer { fts_close(fts) }

        // Directories entered with .descend and not yet closed.
        var open = Set<String>()

        while let entry = fts_read(fts) {
            if isCancelled() { break }
            let info = Int32(entry.pointee.fts_info)
            let path = String(cString: entry.pointee.fts_path)
            let level = Int(entry.pointee.fts_level)

            switch info {
            case FTS_D:
                if directoryPre(path, level, entry.pointee.fts_statp) == .skip {
                    _ = fts_set(fts, entry, FTS_SKIP)
                } else {
                    open.insert(path)
                }
            case FTS_DP, FTS_DNR, FTS_ERR:
                // FTS_DNR/FTS_ERR close an entered directory that couldn't
                // be read; on anything else they're ignored.
                if open.remove(path) != nil {
                    directoryPost(path, level)
                }
            case FTS_F:
                if let st = entry.pointee.fts_statp {
                    file(path, level, st)
                }
            default:
                continue
            }
        }
        return true
    }
}

/// Thread-safe cancel bit for scanners that run off the main thread.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var value: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }
        set {
            lock.lock()
            cancelled = newValue
            lock.unlock()
        }
    }
}
