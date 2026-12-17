/// A short-lived engine that runs a queue of `Action`s, one after another, for one multi-step task
/// (for example "process a new scan" or "transcribe these pages").
///
/// It decides *what* happens next; showing a screen is delegated to a `NavigationCoordinator`, which an
/// action reaches through its own properties or through the context.
///
/// Nothing needs to hold on to a flow while it runs: its processing task keeps it alive until the queue
/// is empty.
@MainActor
public final class FlowCoordinator<Context> {
    /// State shared by the flow's actions.
    public var context: Context

    /// True from the first `enqueue` until the queue has run dry or the flow has stopped.
    public private(set) var isProcessing = false

    private var actionQueue: [any Action<Context>] = []
    private var processingTask: Task<Void, Never>?
    private let logger: FlowLogger
    private let presentError: @MainActor (any Error) -> Void
    private let cleanUpAfterStopping: @MainActor (FlowCoordinator<Context>) async -> Void

    /// - Parameters:
    ///   - context: The flow's starting state.
    ///   - logger: Where to log each step.
    ///   - presentError: Shows an error that stopped the flow. Not called for `CancellationError`.
    ///   - cleanUpAfterStopping: Runs after the flow stops early, cancelled or failed (not after it
    ///     finishes), to put things back, such as a "busy" indicator.
    public init(
        context: Context,
        logger: FlowLogger = .silent,
        presentError: @escaping @MainActor (any Error) -> Void,
        cleanUpAfterStopping: @escaping @MainActor (FlowCoordinator<Context>) async -> Void = { _ in }
    ) {
        self.context = context
        self.logger = logger
        self.presentError = presentError
        self.cleanUpAfterStopping = cleanUpAfterStopping
    }

    // MARK: - Queue

    public func enqueue(_ action: some Action<Context>) {
        actionQueue.append(action)
        logger.log("FlowCoordinator: Enqueued action '\(action.name)'. Queue size: \(actionQueue.count)")
        startProcessingIfIdle()
    }

    public func enqueue(_ actions: [any Action<Context>]) {
        actionQueue.append(contentsOf: actions)
        logger.log("FlowCoordinator: Enqueued \(actions.count) actions. Queue size: \(actionQueue.count)")
        startProcessingIfIdle()
    }

    /// Puts an action at the front of the queue, to run right after the current one. Meant to be called
    /// from inside an action; on an idle flow it waits for the next `enqueue`, as in ContactCapture.
    public func prioritize(_ action: some Action<Context>) {
        actionQueue.insert(action, at: 0)
        logger.log("FlowCoordinator: Prioritized action '\(action.name)'. Queue size: \(actionQueue.count)")
    }

    /// Puts several actions at the front of the queue, in the order given, to run right after the current one: an
    /// action that finds the flow must go back a few steps (a refusal that sends it back through a requirement and
    /// the step that was refused) names them in the order they will run.
    public func prioritize(_ actions: [any Action<Context>]) {
        actionQueue.insert(contentsOf: actions, at: 0)
        logger.log("FlowCoordinator: Prioritized \(actions.count) actions. Queue size: \(actionQueue.count)")
    }

    /// Returns once the queue has run dry or the flow has stopped.
    public func waitUntilFinished() async {
        while isProcessing, let processingTask {
            await processingTask.value
        }
    }

    // MARK: - Engine

    private func startProcessingIfIdle() {
        guard !isProcessing else { return }
        // Set before the task starts, so a second enqueue in the same turn doesn't start a second task.
        isProcessing = true
        processingTask = Task { await processQueue() }
    }

    private func processQueue() async {
        logger.log("FlowCoordinator: Starting to process queue.")

        while !actionQueue.isEmpty {
            let action = actionQueue.removeFirst()
            logger.log("FlowCoordinator: Executing action '\(action.name)'.")

            do {
                try await action.execute(with: self)
            } catch is CancellationError {
                logger.log("FlowCoordinator: Flow cancelled. Clearing queue.")
                actionQueue.removeAll()
                await cleanUpAfterStopping(self)
                break
            } catch {
                logger.log("FlowCoordinator: Flow failed with error: \(error.localizedDescription). Clearing queue.")
                presentError(error)
                actionQueue.removeAll()
                await cleanUpAfterStopping(self)
                break
            }
        }

        isProcessing = false
        logger.log("FlowCoordinator: Queue processing finished.")
    }
}

extension FlowCoordinator where Context == Void {
    /// A flow whose actions share no state.
    public convenience init(
        logger: FlowLogger = .silent,
        presentError: @escaping @MainActor (any Error) -> Void,
        cleanUpAfterStopping: @escaping @MainActor (FlowCoordinator<Context>) async -> Void = { _ in }
    ) {
        self.init(context: (), logger: logger, presentError: presentError, cleanUpAfterStopping: cleanUpAfterStopping)
    }
}
