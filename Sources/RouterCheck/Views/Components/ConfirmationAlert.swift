import SwiftUI

/// Captures the pending confirmation shown by a destructive-action alert.
///
/// SwiftUI can write the alert's `isPresented` binding to `false` before running
/// the confirm button action. The binding setter cancels the store's pending
/// confirmation, so the alert keeps the value captured at presentation time and
/// passes that value to the confirm action instead of re-reading the store later.
@MainActor
public struct ConfirmationAlert {
    public let pending: PendingConfirmation

    public init(pending: PendingConfirmation) {
        self.pending = pending
    }

    /// Returns the pending confirmation for `source`, or `nil` when no confirmation
    /// for that source is waiting.
    public static func presented(store: RouterStore, source: ConfirmationSource) -> ConfirmationAlert? {
        guard let pending = store.pendingConfirmation, pending.source == source else { return nil }
        return ConfirmationAlert(pending: pending)
    }

    /// Builds the alert's `isPresented` binding; dismissing it cancels the pending confirmation.
    public static func isPresentedBinding(store: RouterStore, source: ConfirmationSource) -> Binding<Bool> {
        Binding(
            get: { store.pendingConfirmation?.source == source },
            set: { isPresented in
                if !isPresented {
                    store.cancelPendingConfirmation()
                }
            }
        )
    }

    public var title: String { pending.action.title }
    public var confirmButtonTitle: String { pending.action.confirmButtonTitle }
    public var message: String { pending.action.message }

    /// Runs the confirmation captured at presentation time.
    public func confirm(using store: RouterStore) async {
        await store.performConfirmedAction(pending)
    }

    /// Cancels the confirmation without starting the action.
    public func cancel(using store: RouterStore) {
        store.cancelPendingConfirmation()
    }
}
