import Foundation

/// Small lock-protected value so background threads can share a counter.
final class LockedValue: @unchecked Sendable {
    private var value: Int
    private let lock = NSLock()

    init(_ value: Int) { self.value = value }

    /// Stores `newValue` and returns the previous value.
    func exchange(_ newValue: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let old = value
        value = newValue
        return old
    }
}
