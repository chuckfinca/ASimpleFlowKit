import ASimpleFlowKit
import Combine

/// Stands in for `presentModalStack` and SwiftUI. A modal that leaves the stack takes a few turns of the
/// main actor to animate away; only then is the dismissal reported (`executeOnDismissalQueue`), as
/// SwiftUI's `onDismiss` does. A presentation made while a dismissal is still animating is one SwiftUI
/// drops; the host records it in `presentationsDuringDismissal`, so tests can show the kit never does it.
///
/// For an app's tests as well as the kit's: an app's flow tests drive its real actions against it.
///
/// `person` plays the person at the screen: it is handed each newly presented destination a turn later.
@MainActor
public final class FakeModalHost<Destination: PresentableDestination> {
    private let navigator: NavigationCoordinator<Destination>
    public private(set) var presentedIDs: [Destination.ID] = []
    public private(set) var presentationsDuringDismissal: [Destination.ID] = []
    public private(set) var reportedDismissals = 0
    private var dismissalsInFlight = 0
    private var stackSubscription: AnyCancellable?
    public var person: @MainActor (Destination) -> Void = { _ in }

    public init(_ navigator: NavigationCoordinator<Destination>) {
        self.navigator = navigator
        var previousStack = navigator.modalStack
        stackSubscription = navigator.$modalStack.sink { [weak self] newStack in
            MainActor.assumeIsolated {
                self?.stackWillChange(from: previousStack, to: newStack)
            }
            previousStack = newStack
        }
    }

    public var isDismissing: Bool { dismissalsInFlight > 0 }

    private func stackWillChange(from oldStack: [Destination], to newStack: [Destination]) {
        if newStack.count < oldStack.count {
            animateDismissal()
        } else if newStack.count > oldStack.count, let presented = newStack.last {
            if isDismissing {
                presentationsDuringDismissal.append(presented.id)
            }
            show(presented)
        } else if let replacement = newStack.last, replacement.id != oldStack.last?.id {
            // SwiftUI swaps an item-driven sheet itself: the old one goes (reporting onDismiss), the new comes.
            animateDismissal()
            show(replacement)
        }
    }

    private func show(_ destination: Destination) {
        presentedIDs.append(destination.id)
        Task { @MainActor in
            await Task.yield()
            person(destination)
        }
    }

    private func animateDismissal() {
        dismissalsInFlight += 1
        Task { @MainActor in
            for _ in 0..<5 { await Task.yield() }
            dismissalsInFlight -= 1
            reportedDismissals += 1
            navigator.executeOnDismissalQueue()
        }
    }
}

/// Waits, a turn of the main actor at a time, until `condition` holds.
@MainActor
public func waitUntil(_ condition: () -> Bool, turns: Int = 200) async -> Bool {
    for _ in 0..<turns {
        if condition() { return true }
        await Task.yield()
    }
    return condition()
}
