import XCTest
@testable import ASimpleFlowKit
import ASimpleFlowKitTesting

private struct Record: Action {
    let name: String
    func execute(with coordinator: FlowCoordinator<[String]>) async throws {
        coordinator.context.append(name)
    }
}

private struct Fail: Action {
    let name = "Fail"
    let error: any Error
    func execute(with coordinator: FlowCoordinator<[String]>) async throws {
        throw error
    }
}

private struct Prioritizing: Action {
    let name = "Prioritizing"
    func execute(with coordinator: FlowCoordinator<[String]>) async throws {
        coordinator.context.append(name)
        coordinator.prioritize(Record(name: "Prioritized"))
    }
}

private struct BoomError: Error, Equatable {}

@MainActor
final class FlowCoordinatorTests: XCTestCase {
    private var presentedErrors: [any Error] = []
    private var cleanUps = 0

    private func makeFlow() -> FlowCoordinator<[String]> {
        FlowCoordinator(
            context: [],
            presentError: { [unowned self] in presentedErrors.append($0) },
            cleanUpAfterStopping: { [unowned self] _ in cleanUps += 1 }
        )
    }

    func testRunsActionsInTheOrderEnqueued() async {
        let flow = makeFlow()
        flow.enqueue([Record(name: "A"), Record(name: "B")])
        flow.enqueue(Record(name: "C"))
        await flow.waitUntilFinished()
        XCTAssertEqual(flow.context, ["A", "B", "C"])
        XCTAssertFalse(flow.isProcessing)
        XCTAssertEqual(cleanUps, 0, "Clean-up is for a flow that stopped early, not one that finished")
    }

    func testDoesNotRunActionsSynchronouslyInEnqueue() async {
        let flow = makeFlow()
        flow.enqueue(Record(name: "A"))
        XCTAssertEqual(flow.context, [], "As in ContactCapture, the queue runs in a task, after enqueue returns")
        await flow.waitUntilFinished()
        XCTAssertEqual(flow.context, ["A"])
    }

    func testActionEnqueuedDuringTheFlowRunsLast() async {
        let flow = makeFlow()
        flow.enqueue([
            ClosureAction("EnqueueLater") { $0.enqueue(Record(name: "Later")) },
            Record(name: "B"),
        ])
        await flow.waitUntilFinished()
        XCTAssertEqual(flow.context, ["B", "Later"])
    }

    func testPrioritizedActionRunsNext() async {
        let flow = makeFlow()
        flow.enqueue([Record(name: "A"), Prioritizing(), Record(name: "B")])
        await flow.waitUntilFinished()
        XCTAssertEqual(flow.context, ["A", "Prioritizing", "Prioritized", "B"])
    }

    func testSeveralPrioritizedActionsRunNextInTheOrderGiven() async {
        let flow = makeFlow()
        flow.enqueue([
            ClosureAction("GoBack") { $0.prioritize([Record(name: "Again 1"), Record(name: "Again 2")]) },
            Record(name: "B"),
        ])
        await flow.waitUntilFinished()
        XCTAssertEqual(flow.context, ["Again 1", "Again 2", "B"])
    }

    func testActionsShareTypedContext() async {
        struct Upload { var pageCount = 0; var uploadID: String? }
        let flow = FlowCoordinator(context: Upload(), presentError: { _ in })
        flow.enqueue([
            ClosureAction("Count") { $0.context.pageCount = 3 },
            ClosureAction("Register") { $0.context.uploadID = "upload-\($0.context.pageCount)" },
        ])
        await flow.waitUntilFinished()
        XCTAssertEqual(flow.context.uploadID, "upload-3")
    }

    func testCancellationClearsTheQueueQuietly() async {
        let flow = makeFlow()
        flow.enqueue([Record(name: "A"), Fail(error: CancellationError()), Record(name: "B")])
        await flow.waitUntilFinished()
        XCTAssertEqual(flow.context, ["A"])
        XCTAssertTrue(presentedErrors.isEmpty, "Cancelling isn't an error to show")
        XCTAssertEqual(cleanUps, 1)

        flow.enqueue(Record(name: "C"))
        await flow.waitUntilFinished()
        XCTAssertEqual(flow.context, ["A", "C"], "The cleared queue doesn't come back; the flow can run again")
    }

    func testErrorStopsTheFlowAndReachesTheHandler() async {
        let flow = makeFlow()
        flow.enqueue([Record(name: "A"), Fail(error: BoomError()), Record(name: "B")])
        await flow.waitUntilFinished()
        XCTAssertEqual(flow.context, ["A"])
        XCTAssertEqual(presentedErrors.count, 1)
        XCTAssertEqual(presentedErrors.first as? BoomError, BoomError())
        XCTAssertEqual(cleanUps, 1)
    }

    func testFlowRunsWithoutBeingHeld() async {
        var ran = false
        weak var weakFlow: FlowCoordinator<Void>?
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let flow = FlowCoordinator(presentError: { _ in })
            weakFlow = flow
            flow.enqueue(ClosureAction("Finish") { _ in
                ran = true
                continuation.resume()
            })
        }
        XCTAssertTrue(ran)
        _ = await waitUntil { weakFlow == nil }
        XCTAssertNil(weakFlow, "Released once its queue is done")
    }
}
