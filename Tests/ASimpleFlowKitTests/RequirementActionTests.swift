import XCTest
@testable import ASimpleFlowKit
import ASimpleFlowKitTesting

// The README's example: preconditions shared by many flows, each of which may detour into a sheet.

@MainActor
private final class Account {
    var hasConsented = false
    var isSignedIn = true
    var pageCredits = 0
    private var purchasedCredits = 0

    func buy(_ pages: Int) { purchasedCredits += pages }

    /// Credits reach the account a little after a purchase, as from a server.
    func waitForCredits() async {
        for _ in 0..<3 { await Task.yield() }
        pageCredits += purchasedCredits
        purchasedCredits = 0
    }
}

private struct Transcription {
    var pageCount: Int
    var uploaded = false
}

private struct EnsureConsent: RequirementAction {
    let name = "EnsureConsent"
    let account: Account
    let navigator: NavigationCoordinator<TestDestination>

    func isMet(in coordinator: FlowCoordinator<Transcription>) async throws -> Bool {
        account.hasConsented
    }

    func satisfy(in coordinator: FlowCoordinator<Transcription>) async throws {
        let agreed: Bool = try await navigator.presentAndAwaitResult { .consent(finish: $0) }
        guard agreed else { throw CancellationError() }
        account.hasConsented = true
    }
}

private struct EnsureSignedIn: RequirementAction {
    let name = "EnsureSignedIn"
    let account: Account
    let navigator: NavigationCoordinator<TestDestination>

    func isMet(in coordinator: FlowCoordinator<Transcription>) async throws -> Bool {
        account.isSignedIn
    }

    func satisfy(in coordinator: FlowCoordinator<Transcription>) async throws {
        let signedIn: Bool = try await navigator.presentAndAwaitResult { .signIn(finish: $0) }
        guard signedIn else { throw CancellationError() }
        account.isSignedIn = true
    }
}

private struct EnsurePages: RequirementAction {
    let name = "EnsurePages"
    let account: Account
    let navigator: NavigationCoordinator<TestDestination>

    func isMet(in coordinator: FlowCoordinator<Transcription>) async throws -> Bool {
        account.pageCredits >= coordinator.context.pageCount
    }

    func satisfy(in coordinator: FlowCoordinator<Transcription>) async throws {
        let needed = coordinator.context.pageCount - account.pageCredits
        let choice: PagesChoice = try await navigator.presentAndAwaitResult { .pages(needed: needed, finish: $0) }
        guard case .bought = choice else { throw CancellationError() }
        await account.waitForCredits()
    }
}

@MainActor
final class RequirementActionTests: XCTestCase {
    private var navigator: NavigationCoordinator<TestDestination>!
    private var host: FakeModalHost<TestDestination>!
    private var account: Account!
    private var presentedErrors: [any Error] = []

    override func setUp() async throws {
        navigator = NavigationCoordinator()
        host = FakeModalHost(navigator)
        account = Account()
    }

    private func transcribe(pages: Int) async -> FlowCoordinator<Transcription> {
        let flow = FlowCoordinator(
            context: Transcription(pageCount: pages),
            presentError: { [unowned self] in presentedErrors.append($0) }
        )
        flow.enqueue([
            EnsureConsent(account: account, navigator: navigator),
            EnsureSignedIn(account: account, navigator: navigator),
            EnsurePages(account: account, navigator: navigator),
            ClosureAction("Upload") { $0.context.uploaded = true },
        ])
        await flow.waitUntilFinished()
        return flow
    }

    func testMetRequirementsPresentNothing() async {
        account.hasConsented = true
        account.pageCredits = 10
        let flow = await transcribe(pages: 3)
        XCTAssertTrue(flow.context.uploaded)
        XCTAssertEqual(host.presentedIDs, [])
    }

    func testEachUnmetRequirementDetoursThroughItsSheetThenTheFlowGoesOn() async {
        account.isSignedIn = false
        host.person = { [account] destination in
            switch destination {
            case .consent(let finish): finish(true)
            case .signIn(let finish): finish(true)
            case .pages(_, let finish):
                // Buys two pages each time the sheet is offered.
                account!.buy(2)
                finish(.bought(2))
            case .info: break
            }
        }

        let flow = await transcribe(pages: 3)

        XCTAssertTrue(flow.context.uploaded)
        XCTAssertEqual(account.pageCredits, 4)
        XCTAssertEqual(host.presentedIDs, ["consent", "signIn", "pages", "pages"],
                       "Two pages weren't enough, so the pages sheet was offered again")
        XCTAssertEqual(host.presentationsDuringDismissal, [], "Each sheet waited for the one before to go")
        XCTAssertTrue(navigator.modalStack.isEmpty)
        XCTAssertTrue(presentedErrors.isEmpty)
    }

    func testDecliningStopsTheFlowQuietly() async {
        host.person = { destination in
            if case .consent(let finish) = destination { finish(false) }
        }
        let flow = await transcribe(pages: 1)
        XCTAssertFalse(flow.context.uploaded)
        XCTAssertEqual(host.presentedIDs, ["consent"])
        XCTAssertTrue(presentedErrors.isEmpty)
    }

    func testSwipingThePagesSheetAwayStopsTheFlow() async {
        account.hasConsented = true
        host.person = { [navigator] destination in
            if case .pages = destination { navigator!.dismiss() }
        }
        let flow = await transcribe(pages: 1)
        XCTAssertFalse(flow.context.uploaded)
        XCTAssertEqual(host.presentedIDs, ["pages"])
    }
}
