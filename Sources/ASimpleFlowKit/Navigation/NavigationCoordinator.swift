import Combine

/// A long-lived service that holds the app's stack of presented modals.
///
/// `modalStack` is the single source of truth for which sheet or full-screen cover is up; the
/// `presentModalStack` view modifier, on the app's root view, presents and dismisses as it changes.
/// It doesn't know why a modal is shown; a `FlowCoordinator`'s actions decide that and call `present`.
///
/// The presenter only shows the top sheet and the top full-screen cover, from the root view. Presenting
/// while a dismissal is still animating is dropped by SwiftUI, so a step that follows a dismissal waits for
/// it: `queueOnDismiss`, `dismissAndWait` and `presentAndAwaitResult` all resume only once the presenter
/// reports the modal has gone.
@MainActor
public final class NavigationCoordinator<Destination: PresentableDestination>: ObservableObject {
    @Published public private(set) var modalStack: [Destination] = []

    private var actionsAfterNextDismissal: [() -> Void] = []
    private var pendingAnswers: [Destination.ID: any PendingModalAnswer] = [:]
    private let logger: FlowLogger

    public init(logger: FlowLogger = .silent) {
        self.logger = logger
    }

    // MARK: - Presenting

    /// Presents a new modal on top of the stack.
    public func present(_ destination: Destination) {
        logger.log("NavigationCoordinator: Presenting '\(destination.id)'. Stack count will be \(modalStack.count + 1).")
        modalStack.append(destination)
    }

    /// Swaps the top modal for another (or presents it if nothing is up).
    public func replace(with destination: Destination) {
        guard let replaced = modalStack.last else {
            present(destination)
            return
        }
        logger.log("NavigationCoordinator: Replacing top modal with '\(destination.id)'.")
        modalStack[modalStack.count - 1] = destination
        // Settled at once, not after the dismissal: if the new destination has the same id SwiftUI sees no
        // change and no dismissal is ever reported.
        pendingAnswers.removeValue(forKey: replaced.id)?.settle()
    }

    /// Dismisses the top modal.
    public func dismiss() {
        guard let dismissed = modalStack.popLast() else { return }
        logger.log("NavigationCoordinator: Dismissing top modal '\(dismissed.id)'.")
        if let pendingAnswer = pendingAnswers.removeValue(forKey: dismissed.id) {
            queueOnDismiss { pendingAnswer.settle() }
        }
    }

    // MARK: - After a dismissal

    /// Schedules work for right after the next dismissal has finished (for example presenting another
    /// modal). Several queued closures all run, in the order they were queued.
    public func queueOnDismiss(action: @escaping () -> Void) {
        logger.log("NavigationCoordinator: An action has been queued for the next dismissal.")
        actionsAfterNextDismissal.append(action)
    }

    /// Called by the presenter when a modal has finished going away. Call it yourself only if you present
    /// `modalStack` with something other than `presentModalStack`.
    public func executeOnDismissalQueue() {
        guard !actionsAfterNextDismissal.isEmpty else { return }
        // Taken before running, so a closure that queues more work queues it for the *next* dismissal.
        let actions = actionsAfterNextDismissal
        actionsAfterNextDismissal.removeAll()
        logger.log("NavigationCoordinator: Running \(actions.count) post-dismissal action(s).")
        for action in actions {
            action()
        }
    }

    /// Dismisses the top modal and returns once it has gone. Returns at once if nothing is presented.
    public func dismissAndWait() async {
        guard !modalStack.isEmpty else { return }
        await withCheckedContinuation { continuation in
            queueOnDismiss { continuation.resume() }
            dismiss()
        }
    }

    // MARK: - Awaiting a modal's answer

    /// Presents a modal and waits for the person's answer in it.
    ///
    /// `makeDestination` receives `finish`; the modal calls it with its answer (as ContactCapture's views
    /// call `onComplete`). The navigator then dismisses the modal and returns the answer once it has gone,
    /// so the flow's next step can present straight away. If the modal goes without an answer (swiped
    /// away, dismissed by a button that doesn't call `finish`, replaced), this throws `CancellationError`,
    /// which stops a flow quietly. An answer given just before or just after the modal starts going away
    /// still counts; only the first answer is kept.
    ///
    /// The modal must be presented by `presentModalStack` (or something that calls
    /// `executeOnDismissalQueue`), or this never returns.
    public func presentAndAwaitResult<Result: Sendable>(
        _ makeDestination: (_ finish: @escaping @MainActor (Result) -> Void) -> Destination
    ) async throws -> Result {
        try await withCheckedThrowingContinuation { continuation in
            let pendingResult = PendingModalResult<Result>(continuation)
            let destination = makeDestination { [weak self] result in
                self?.deliver(result, to: pendingResult)
            }
            pendingAnswers[destination.id] = pendingResult
            present(destination)
        }
    }

    private func deliver<Result>(_ result: Result, to pendingResult: PendingModalResult<Result>) {
        guard pendingResult.accept(result) else { return }
        guard let id = pendingAnswers.first(where: { $0.value === pendingResult })?.key else {
            // Already off the stack; its dismissal settles it with this answer.
            return
        }
        if modalStack.last?.id == id {
            dismiss()
        } else {
            // Another modal is on top of it. Answer now and leave both on screen; dismissing from
            // underneath would take down the wrong one.
            pendingAnswers.removeValue(forKey: id)?.settle()
        }
    }
}
