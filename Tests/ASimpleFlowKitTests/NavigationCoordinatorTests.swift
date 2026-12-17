import XCTest
@testable import ASimpleFlowKit
import ASimpleFlowKitTesting

@MainActor
final class NavigationCoordinatorTests: XCTestCase {
    private var navigator: NavigationCoordinator<TestDestination>!
    private var host: FakeModalHost<TestDestination>!

    override func setUp() async throws {
        navigator = NavigationCoordinator()
        host = FakeModalHost(navigator)
    }

    // MARK: - Stack

    func testPresentReplaceDismiss() {
        navigator.present(.info("a"))
        navigator.present(.info("b"))
        navigator.replace(with: .info("c"))
        XCTAssertEqual(navigator.modalStack.map(\.id), ["a", "c"])
        navigator.dismiss()
        XCTAssertEqual(navigator.modalStack.map(\.id), ["a"])
        navigator.dismiss()
        navigator.dismiss()
        XCTAssertTrue(navigator.modalStack.isEmpty)
    }

    // MARK: - queueOnDismiss

    func testQueuedWorkRunsOnlyOnceTheDismissalIsReported() async {
        navigator.present(.info("a"))
        var ran = 0
        navigator.queueOnDismiss { ran += 1 }
        navigator.dismiss()
        XCTAssertEqual(ran, 0, "Not when the stack changes: the modal is still animating away")
        XCTAssertTrue(host.isDismissing)

        let reported = await waitUntil { self.host.reportedDismissals == 1 }
        XCTAssertTrue(reported)
        XCTAssertEqual(ran, 1)

        navigator.present(.info("b"))
        navigator.dismiss()
        _ = await waitUntil { self.host.reportedDismissals == 2 }
        XCTAssertEqual(ran, 1, "Queued work runs once")
    }

    func testEverythingQueuedRunsInOrder() {
        var order: [Int] = []
        navigator.queueOnDismiss { order.append(1) }
        navigator.queueOnDismiss { order.append(2) }
        navigator.executeOnDismissalQueue()
        XCTAssertEqual(order, [1, 2])
    }

    func testWorkQueuedByQueuedWorkWaitsForTheNextDismissal() {
        var order: [String] = []
        navigator.queueOnDismiss { [navigator] in
            order.append("first")
            navigator!.queueOnDismiss { order.append("second") }
        }
        navigator.executeOnDismissalQueue()
        XCTAssertEqual(order, ["first"])
        navigator.executeOnDismissalQueue()
        XCTAssertEqual(order, ["first", "second"])
    }

    func testDismissAndWaitReturnsOnceTheModalHasGone() async {
        navigator.present(.info("a"))
        await navigator.dismissAndWait()
        XCTAssertEqual(host.reportedDismissals, 1)
        XCTAssertFalse(host.isDismissing)
    }

    func testDismissAndWaitWithNothingPresentedReturnsAtOnce() async {
        await navigator.dismissAndWait()
        XCTAssertEqual(host.reportedDismissals, 0)
    }

    // MARK: - Awaiting an answer

    func testAwaitedAnswerArrivesAfterTheModalHasGone() async throws {
        host.person = { if case .consent(let finish) = $0 { finish(true) } }
        let agreed: Bool = try await navigator.presentAndAwaitResult { .consent(finish: $0) }
        XCTAssertTrue(agreed)
        XCTAssertTrue(navigator.modalStack.isEmpty)
        XCTAssertEqual(host.reportedDismissals, 1)
        XCTAssertFalse(host.isDismissing, "The next step can present without SwiftUI dropping it")
    }

    func testSwipingTheModalAwayCancels() async {
        host.person = { [navigator] _ in navigator!.dismiss() }
        do {
            let _: Bool = try await navigator.presentAndAwaitResult { .consent(finish: $0) }
            XCTFail("Expected CancellationError")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertFalse(host.isDismissing)
    }

    func testAnswerGivenJustAfterTheModalStartsGoingStillCounts() async throws {
        // A view whose Done button dismisses, then reports its answer as it disappears.
        host.person = { [navigator] destination in
            guard case .consent(let finish) = destination else { return }
            navigator!.dismiss()
            finish(true)
        }
        let agreed: Bool = try await navigator.presentAndAwaitResult { .consent(finish: $0) }
        XCTAssertTrue(agreed)
        XCTAssertEqual(host.reportedDismissals, 1)
    }

    func testOnlyTheFirstAnswerIsKept() async throws {
        host.person = { destination in
            guard case .pages(_, let finish) = destination else { return }
            finish(.bought(5))
            finish(.notNow)
        }
        let choice: PagesChoice = try await navigator.presentAndAwaitResult { .pages(needed: 5, finish: $0) }
        XCTAssertEqual(choice, .bought(5))
        XCTAssertTrue(navigator.modalStack.isEmpty, "Dismissed once, not twice")
    }

    func testReplacingTheAwaitedModalCancels() async {
        host.person = { [navigator] _ in navigator!.replace(with: .info("other")) }
        do {
            let _: Bool = try await navigator.presentAndAwaitResult { .consent(finish: $0) }
            XCTFail("Expected CancellationError")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(navigator.modalStack.map(\.id), ["other"])
    }

    func testAnswerFromAModalUnderAnotherLeavesBothUp() async throws {
        var finishConsent: (@MainActor (Bool) -> Void)?
        host.person = { [navigator] destination in
            guard case .consent(let finish) = destination else { return }
            finishConsent = finish
            navigator!.present(.info("help"))
        }
        let answer = Task { try await self.navigator.presentAndAwaitResult { .consent(finish: $0) } as Bool }
        _ = await waitUntil { self.navigator.modalStack.count == 2 }
        finishConsent?(true)
        let agreed = try await answer.value
        XCTAssertTrue(agreed)
        XCTAssertEqual(navigator.modalStack.map(\.id), ["consent", "help"])
    }

    // MARK: - Sheet after sheet

    func testTheFakeHostCatchesAPresentationDuringADismissal() {
        // The control for the requirement tests: presenting straight after dismiss() is what SwiftUI drops.
        navigator.present(.info("a"))
        navigator.dismiss()
        navigator.present(.info("b"))
        XCTAssertEqual(host.presentationsDuringDismissal, ["b"])
    }

    func testSheetAfterSheetWaitsForTheFirstToGo() async throws {
        host.person = { destination in
            switch destination {
            case .consent(let finish): finish(true)
            case .pages(_, let finish): finish(.bought(3))
            default: break
            }
        }
        let agreed: Bool = try await navigator.presentAndAwaitResult { .consent(finish: $0) }
        let choice: PagesChoice = try await navigator.presentAndAwaitResult { .pages(needed: 3, finish: $0) }
        XCTAssertTrue(agreed)
        XCTAssertEqual(choice, .bought(3))
        XCTAssertEqual(host.presentedIDs, ["consent", "pages"])
        XCTAssertEqual(host.presentationsDuringDismissal, [])
    }
}
