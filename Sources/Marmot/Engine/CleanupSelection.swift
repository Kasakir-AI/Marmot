import Foundation

/// Which cleanup categories stay checked after a scan.
/// Trash is never chosen for the user. A rescan keeps a touched category
/// only while it still has items; untouched categories get the default
/// (non-empty, not Trash).
enum CleanupSelection {

    static let trashID = "trash"

    static func defaults(for categories: [CleanupCategory]) -> Set<String> {
        Set(categories.filter { $0.id != trashID && !$0.items.isEmpty }.map(\.id))
    }

    static func afterScan(previous: Set<String>,
                          touched: Set<String>,
                          categories: [CleanupCategory]) -> Set<String> {
        let defaults = defaults(for: categories)
        var next = Set<String>()
        for category in categories {
            if touched.contains(category.id) {
                if previous.contains(category.id) && !category.items.isEmpty { next.insert(category.id) }
            } else if defaults.contains(category.id) {
                next.insert(category.id)
            }
        }
        return next
    }
}
