import Combine
@testable import ASimpleFlowKit

/// The destinations the tests present: an enum carrying each sheet's `finish`, as an app's would.
enum TestDestination: PresentableDestination {
    case consent(finish: @MainActor (Bool) -> Void)
    case signIn(finish: @MainActor (Bool) -> Void)
    case pages(needed: Int, finish: @MainActor (PagesChoice) -> Void)
    case info(String)

    var id: String {
        switch self {
        case .consent: "consent"
        case .signIn: "signIn"
        case .pages: "pages"
        case .info(let name): name
        }
    }

    var presentationStyle: PresentationStyle {
        switch self {
        case .signIn: .fullScreenCover
        default: .sheet
        }
    }
}

enum PagesChoice: Sendable, Equatable {
    case bought(Int)
    case notNow
}

/// Stands in for `presentModalStack` and SwiftUI. A modal that leaves the stack takes a few turns of the
/// main actor to animate away; only then is the dismissal reported (`executeOnDismissalQueue`), as
/// SwiftUI's `onDismiss` does. A presentation made while a dismissal is still animating is one SwiftUI
/// drops; the host records it in `presentationsDuringDismissal`, so tests can show the kit never does it.
///
/// `person` plays the person at the screen: it is handed each newly presented destination a turn later.
@MainActor
final class FakeModalHost {
    private let navigator: NavigationCoordinator<TestDestination>
    private(set) var presentedIDs: [String] = []
    private(set) var presentationsDuringDismissal: [String] = []
    private(set) var reportedDismissals = 0
    private var dismissalsInFlight = 0
    private var stackSubscription: AnyCancellable?
    var person: @MainActor (TestDestination) -> Void = { _ in }

    init(_ navigator: NavigationCoordinator<TestDestination>) {
        self.navigator = navigator
        var previousStack = navigator.modalStack
        stackSubscription = navigator.$modalStack.sink { [weak self] newStack in
            MainActor.assumeIsolated {
                self?.stackWillChange(from: previousStack, to: newStack)
            }
            previousStack = newStack
        }
    }

    var isDismissing: Bool { dismissalsInFlight > 0 }

    private func stackWillChange(from oldStack: [TestDestination], to newStack: [TestDestination]) {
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

    private func show(_ destination: TestDestination) {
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
func waitUntil(_ condition: () -> Bool, turns: Int = 200) async -> Bool {
    for _ in 0..<turns {
        if condition() { return true }
        await Task.yield()
    }
    return condition()
}
