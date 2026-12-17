/// **Gate:** A precondition many flows share (consent given, signed in, enough credits). If it isn't met
/// the action tries to meet it, usually by presenting a sheet and awaiting the person's answer with
/// `NavigationCoordinator.presentAndAwaitResult`, then checks again; the rest of the flow runs only once it
/// is met.
///
/// `satisfy` throws `CancellationError` when the person declines; that stops the flow quietly. Because the
/// check is repeated after every `satisfy`, a requirement can take several rounds (buy credits, wait for
/// them to arrive, find there still aren't enough, offer the sheet again).
///
/// A conforming type writes only `name`, `isMet` and `satisfy`; `execute` comes from the extension.
@MainActor
public protocol RequirementAction<Context>: Action {
    // Restated so a conforming type's `Context` is inferred from `isMet`, without a typealias.
    associatedtype Context

    /// Whether the precondition holds now.
    func isMet(in coordinator: FlowCoordinator<Context>) async throws -> Bool

    /// One attempt to meet the precondition. Returning means "check again"; throwing stops the flow.
    func satisfy(in coordinator: FlowCoordinator<Context>) async throws
}

extension RequirementAction {
    public func execute(with coordinator: FlowCoordinator<Context>) async throws {
        while try await !isMet(in: coordinator) {
            try await satisfy(in: coordinator)
        }
    }
}
