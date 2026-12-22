import Foundation

/// Keyboard selection for the command palette. Index stays inside the list.
enum PaletteSelection {

    static func clamp(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index, 0), count - 1)
    }

    static func move(_ index: Int, delta: Int, count: Int) -> Int {
        clamp(index + delta, count: count)
    }
}
