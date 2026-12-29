import Foundation

/// Tracks transient confirmation state after copying a value to the pasteboard.
public struct CopyFeedbackState: Equatable, Sendable {
    public private(set) var isCopied: Bool = false
    public private(set) var copiedValue: String?
    public private(set) var generation: UInt64 = 0

    public init() {}

    /// Marks `value` as copied and returns a generation token for safe auto-reset.
    @discardableResult
    public mutating func markCopied(value: String) -> UInt64 {
        generation &+= 1
        copiedValue = value
        isCopied = true
        return generation
    }

    /// Resets feedback only when `token` matches the latest copy event, preventing
    /// stale timers from dismissing a newer confirmation.
    @discardableResult
    public mutating func resetIfCurrent(generation token: UInt64) -> Bool {
        guard token == generation else { return false }
        isCopied = false
        copiedValue = nil
        return true
    }

    /// Immediately clears any active copy confirmation.
    public mutating func reset() {
        generation &+= 1
        isCopied = false
        copiedValue = nil
    }
}
