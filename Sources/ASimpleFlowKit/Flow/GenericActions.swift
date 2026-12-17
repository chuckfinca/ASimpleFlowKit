/// **UI step:** Dismisses the top modal and waits until the presentation system says it has gone before
/// the flow goes on. The safe way to go from one modal to another (Settings -> Login, Review -> Contacts):
/// SwiftUI drops a presentation asked for while another is still animating away.
@MainActor
public struct DismissAction<Context, Destination: PresentableDestination>: Action {
    public let name = "Dismiss"
    private let navigator: NavigationCoordinator<Destination>

    public init(_ navigator: NavigationCoordinator<Destination>) {
        self.navigator = navigator
    }

    public func execute(with coordinator: FlowCoordinator<Context>) async throws {
        await navigator.dismissAndWait()
    }
}

/// A step written inline, for one-off work such as ContactCapture's `SignalCompletionAction`
/// (`ClosureAction("SignalCompletion") { _ in subject.send() }`).
@MainActor
public struct ClosureAction<Context>: Action {
    public let name: String
    private let body: @MainActor (FlowCoordinator<Context>) async throws -> Void

    public init(_ name: String, _ body: @escaping @MainActor (FlowCoordinator<Context>) async throws -> Void) {
        self.name = name
        self.body = body
    }

    public func execute(with coordinator: FlowCoordinator<Context>) async throws {
        try await body(coordinator)
    }
}
