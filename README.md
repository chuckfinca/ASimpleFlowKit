# ASimpleFlowKit

Multi-step flows and modal navigation for SwiftUI apps: scan, then sign in, then pay, then upload, with each step
able to stop the rest or detour through a sheet. Taken from ContactCapture, an app where they were hard to get right.

- **`FlowCoordinator<Context>`** runs a queue of **`Action`s**, one at a time, sharing a typed context.
  An action that throws stops the flow: `CancellationError` quietly, any other error through your handler.
- **`NavigationCoordinator<Destination>`** holds the stack of presented sheets and full-screen covers;
  **`presentModalStack`** on the root view presents it.
- **`queueOnDismiss`**, **`dismissAndWait`** and **`presentAndAwaitResult`** let a flow go on only once a
  modal has finished going away, so the next sheet isn't dropped by SwiftUI.
- **`RequirementAction`** is a gate many flows share (consent, signed in, enough credits): check, and if
  the check fails, detour through a sheet and check again.

## Requirements

- iOS 16.0+ (macOS 13+ builds everything but the SwiftUI host, so `swift test` runs on a Mac)
- Swift 6 (swift-tools 6.0; the package builds in the Swift 6 language mode)
- Xcode 16.0+

## Installation

In Xcode: File → Add Package Dependencies, then `https://github.com/chuckfinca/ASimpleFlowKit`. In a `Package.swift`:

```swift
dependencies: [
    // Before 1.0, a minor version may change the API.
    .package(url: "https://github.com/chuckfinca/ASimpleFlowKit", .upToNextMinor(from: "0.1.0"))
]
```

## Quick start

### Destinations and the host

The app says what can be presented, usually an enum that carries what each modal needs, including the
`finish` closure a modal calls with its answer:

```swift
enum AppDestination: PresentableDestination {
    case consent(finish: @MainActor (Bool) -> Void)
    case pages(needed: Int, finish: @MainActor (PagesChoice) -> Void)
    case settings

    var id: String {
        switch self {
        case .consent: "consent"
        case .pages: "pages"
        case .settings: "settings"
        }
    }

    var presentationStyle: PresentationStyle { .sheet }
}
```

Present the stack once, on the root view, mapping each destination to its view:

```swift
RootView()
    .presentModalStack(navigator) { destination in
        switch destination {
        case .consent(let finish): ConsentSheet(onComplete: finish)
        case .pages(let needed, let finish): PagesSheet(needed: needed, onComplete: finish)
        case .settings: SettingsView()
        }
    }
```

The navigator is put in each modal's environment (`@EnvironmentObject var navigator:
NavigationCoordinator<AppDestination>`). Add anything else the modals need inside the closure. An error
alert on the root view can't show while a sheet is up, so if your error handler shows alerts, put the alert on
every modal too.

If you'd rather not define a destination type, `PresentableModal` (any view, type-erased) is a
ready-made one: `NavigationCoordinator<PresentableModal>` and `.presentModalStack(navigator)`.

### A flow

```swift
struct Transcription { var pageCount: Int; var uploadID: String? }

struct RegisterUpload: Action {
    let name = "RegisterUpload"
    let api: TranscriptionAPI

    func execute(with coordinator: FlowCoordinator<Transcription>) async throws {
        coordinator.context.uploadID = try await api.register(pages: coordinator.context.pageCount)
    }
}

let flow = FlowCoordinator(
    context: Transcription(pageCount: 3),
    logger: FlowLogger { message in log.debug("\(message)") },
    presentError: { error in errors.present(error) },
    cleanUpAfterStopping: { _ in viewModel.isWorking = false }
)
flow.enqueue([EnsureConsent(...), EnsurePages(...), RegisterUpload(api: api), Upload(...)])
```

Nothing needs to keep the flow: it lives until its queue is done. `await flow.waitUntilFinished()` if
you want to know when. Inside an action, `coordinator.prioritize(_:)` runs an action next (or, given an
array, several, in that order) and `coordinator.enqueue(_:)` adds one to the end.

A step that finds the flow must go back, such as an upload the server refuses for want of credits, puts the
requirement and itself in front again:

```swift
case .notEnoughPages(let shortfall):
    coordinator.context.shortfall = shortfall
    coordinator.prioritize([ensurePages, self])   // EnsurePages, then this step again, then the rest
```

### Requirements that detour through a sheet

A requirement writes `isMet` and `satisfy`; the kit runs `satisfy` until `isMet` is true. `satisfy`
presents its sheet, awaits the answer, and throws `CancellationError` if the person says no, which stops
the flow without an error alert:

```swift
struct EnsurePages: RequirementAction {
    let name = "EnsurePages"
    let account: Account
    let navigator: NavigationCoordinator<AppDestination>

    func isMet(in coordinator: FlowCoordinator<Transcription>) async throws -> Bool {
        account.pageCredits >= coordinator.context.pageCount
    }

    func satisfy(in coordinator: FlowCoordinator<Transcription>) async throws {
        let needed = coordinator.context.pageCount - account.pageCredits
        let choice: PagesChoice = try await navigator.presentAndAwaitResult { finish in
            .pages(needed: needed, finish: finish)
        }
        guard case .bought = choice else { throw CancellationError() }
        await account.waitForCredits()
        // Returning means "check again": if the credits still fall short the sheet is offered again.
    }
}
```

`EnsureConsent → EnsureSignedIn → EnsurePages → Upload`, with two rounds of buying pages, is tested in
`Tests/ASimpleFlowKitTests/RequirementActionTests.swift`.

### Awaiting a modal's answer

`presentAndAwaitResult` hands your destination a `finish` closure. When the modal calls it, the navigator
dismisses the modal and returns the answer **after** the dismissal has finished, so the next step may
present at once. A modal that goes without answering (swiped away, a Close button that only dismisses,
replaced by another) throws `CancellationError`. An answer given just before or just after the modal starts
going (a Done button that dismisses, then reports from `onDisappear`) still counts; only the first answer is
kept. The answer type must be `Sendable`.

A modal that wants to take a result without a flow waiting still can: give it a closure of your own and `present` it.

### Dismiss, then do something

```swift
navigator.queueOnDismiss { navigator.present(.settings) }
navigator.dismiss()
```

or, in a flow, `DismissAction(navigator)` / `await navigator.dismissAndWait()`. Queued work runs when the
host reports the modal has gone (`.sheet(onDismiss:)` / `.fullScreenCover(onDismiss:)`), not when the stack
changes.

## Design choices

- **The context is the app's own type**, not a dictionary: a missing or mistyped value is a compile error. Use
  `FlowCoordinator<Void>` when actions share nothing.
- **No app types in the kit.** Actions hold their own dependencies; showing an error, cleaning up after a stop and
  logging are handlers the app passes in (`FlowLogger` is silent by default).
- **On an error:** show it, clear the queue, clean up. On cancel: clear the queue, clean up. On success, neither.
- **`queueOnDismiss` keeps every closure**, in order. Keeping only the latest would leave a flow waiting forever if
  the one replaced was about to resume it. Closures are taken out before they run, so one may queue more work.
- **`dismissAndWait()` returns at once when nothing is presented**, rather than waiting for a later, unrelated
  dismissal.
- **`presentAndAwaitResult` answers exactly once**, including when the sheet is swiped away or answered twice: the
  cases that leak or double-resume a hand-written continuation.
- **`modalStack` can only be read from outside**, as writing it would skip awaited answers.

## Limits

- The presenter is one `.sheet` and one `.fullScreenCover` on the root view, each showing the top destination of its
  style. A second sheet replaces the first rather than stacking over it, and presenting a sheet while a full-screen
  cover is up is left to SwiftUI.
- It doesn't measure a sheet before showing it: size the sheet in its own view with
  `.presentationDetents([.height(contentHeight)])`.
- It doesn't present over UIKit screens; that stays app code.

## Tests

`swift test` (Mac) or `xcodebuild test` on an iOS simulator. The SwiftUI host itself is only built, not
tested; the tests stand in for it with `FakeModalHost`, which reports a dismissal a few main-actor turns
after the stack changes, as SwiftUI's `onDismiss` does after the animation, and records any presentation
made while a dismissal is still in flight (what SwiftUI drops). What that proves is the kit's ordering,
not SwiftUI's behaviour.

### Testing an app's flows

`FakeModalHost` is a product of its own, **`ASimpleFlowKitTesting`**, so an app's unit tests can run its real
actions against it. Add it to the test target only (XcodeGen: `- package: ASimpleFlowKit` with
`product: ASimpleFlowKitTesting`), then:

```swift
let navigator = NavigationCoordinator<AppDestination>()
let host = FakeModalHost(navigator)
host.person = { destination in
    if case .consent(let answer) = destination { answer(true) }   // plays the person at the screen
}
await flow.transcribe(bundle).waitUntilFinished()
XCTAssertEqual(host.presentedIDs, ["consent"])
XCTAssertEqual(host.presentationsDuringDismissal, [])
```

That covers, for example, consent declined, a purchase made twice before the balance is enough, and a refusal at the
upload going back through a requirement.
