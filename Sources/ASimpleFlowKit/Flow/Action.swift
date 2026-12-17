/// A single, self-contained step in a flow.
///
/// An action that throws stops the flow: `CancellationError` stops it quietly (the person backed out),
/// any other error stops it and reaches the flow's `presentError` handler.
@MainActor
public protocol Action<Context> {
    /// The flow's shared state, the same type for every action in one flow.
    associatedtype Context

    /// A descriptive name for logging.
    var name: String { get }

    /// Does the step's work.
    /// - Parameter coordinator: The flow running this action: read and write `coordinator.context`,
    ///   enqueue later steps or `prioritize` one to run next.
    func execute(with coordinator: FlowCoordinator<Context>) async throws
}
