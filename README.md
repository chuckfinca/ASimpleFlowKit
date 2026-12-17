# ASimpleFlowKit

Multi-step flows and modal navigation for SwiftUI apps, taken from ContactCapture
(`Core/Flows/` and `UI/Coordinators/`), where they were hard to get right.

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

Checked out beside the app, as a local package. In an XcodeGen `project.yml`:

```yaml
packages:
  ASimpleFlowKit:
    path: ../../ASimpleFlowKit
targets:
  MyApp:
    dependencies:
      - package: ASimpleFlowKit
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
alert on the root view can't show while a sheet is up, which is why ContactCapture also puts its error
alert on every modal; do the same here if your error handler shows alerts.

If you'd rather not define a destination type, `PresentableModal` (ContactCapture's type-erased view) is a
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

A modal that wants to take a result without a flow waiting (ContactCapture's paywall "presenter-controlled"
`onComplete`) still can: give it a closure of your own and `present` it.

### Dismiss, then do something

```swift
navigator.queueOnDismiss { navigator.present(.settings) }
navigator.dismiss()
```

or, in a flow, `DismissAction(navigator)` / `await navigator.dismissAndWait()`. Queued work runs when the
host reports the modal has gone (`.sheet(onDismiss:)` / `.fullScreenCover(onDismiss:)`), not when the stack
changes.

## What changed from ContactCapture, and why

ContactCapture itself is not changed; it can move onto this package later.

| ContactCapture | Here | Why |
| --- | --- | --- |
| `FlowCoordinator(appState:)`; actions reach everything through `coordinator.appState` | `FlowCoordinator<Context>(context:logger:presentError:cleanUpAfterStopping:)`; actions hold their own dependencies (or find them in the context) | No app types in a shared kit. |
| `contextData: [String: Any]` with `setContext(_:for: ContextKey)` / `getContext(for:)` | `coordinator.context`, a value of the app's own type | A missing or mistyped value is a compile error, not a `fatalError` at run time. Use `FlowCoordinator<Void>` when actions share nothing. |
| `Action` with `execute(with: FlowCoordinator)` | `Action<Context>` with `execute(with: FlowCoordinator<Context>)` | Follows from the typed context. Action types are unchanged otherwise; the context type is inferred from `execute`. |
| Error: `appState.errorCoordinator.present(error:)`; after cancel or error: `resetViewModelState()` (reads the view model out of the context and sets `isCapturing = false`) | `presentError` and `cleanUpAfterStopping` handlers, given at init | Same order as before: on error, show it, clear the queue, clean up; on cancel, clear the queue, clean up; neither on success. |
| `Logger.log` / `print` | `FlowLogger`, injected, silent by default | No app logger in the kit. Messages are the same. |
| `enqueue` started a new `Task` whenever `isProcessing` was false, and `processQueue` set it | `isProcessing` is set before the task starts | Two `enqueue`s in one turn could start two tasks (the second returned at once). Same visible behaviour; it lets `waitUntilFinished` track the one task. Actions still run after `enqueue` returns, never inside it. |
| `NavigationCoordinator` over `PresentableModal` | `NavigationCoordinator<Destination: PresentableDestination>`; `PresentableModal` kept as one such destination | An app can present an enum of typed destinations and build the views in one place. |
| `modalStack` publicly settable | `public private(set)` | Nothing outside the coordinator wrote it; writing it directly would skip awaited answers. |
| `queueOnDismiss` kept **one** closure; a second call replaced the first | Keeps all, runs them in order | A replaced closure that was resuming a flow's continuation would hang that flow forever. |
| `executeOnDismissalQueue` ran the closure, then cleared the slot | Takes the queued closures, clears, then runs them | A closure that queued more work for the next dismissal had it erased. |
| `DismissAction` queued its resume and called `dismiss()` even with nothing presented | `dismissAndWait()` returns at once if the stack is empty | Otherwise the flow waited for some unrelated later dismissal. |
| Awaiting a modal's answer by hand: `withCheckedThrowingContinuation` + `onComplete` + dismiss + resume in the dismiss completion (`ShowAuthenticationAction`) | `presentAndAwaitResult` does exactly that through the stack | One tested implementation of the pattern, including the cases that leak or double-resume a continuation when hand-written (swiped away, answered twice). |
| `ModalPresenter` injected `AppState`, `AuthService`, `ErrorCoordinator` and the error alert into every modal | Injects only the navigator; the app's `content` closure adds the rest | No app types in the kit. |
| No requirement actions; `EnsureAuthenticatedAction` used `prioritize(ShowAuthenticationAction())` | `RequirementAction` (check, satisfy, check again) | Many flows share preconditions that detour into a sheet; `prioritize` still works for the old shape. |

The presenter is otherwise the same: one `.sheet` and one `.fullScreenCover`, both on the root view,
each showing the top destination of its style; swiping a sheet away pops the stack only if that sheet is
on top; both report dismissals to `executeOnDismissalQueue`. So, as in ContactCapture, a second sheet
replaces the first on screen rather than stacking over it, and a sheet presented while a full-screen
cover is up is a SwiftUI matter the kit doesn't solve.

## Left out

- **Measure-then-present** (`measure(view:thenPresent:)`, `completeMeasurement`, `viewWithMeasurementLogic`).
  In ContactCapture nothing calls it and no view hosts `viewWithMeasurementLogic`, so it can't run. The
  consent sheet that needed it sizes itself instead: `.readSize` on its content, then
  `.presentationDetents([.height(contentHeight)])`. That is a few lines in the sheet's own view and needs
  nothing from a coordinator.
- **`ErrorCoordinator`** and the global error alert: app UI; pass `presentError` instead.
- **ContactCapture's actions** (scan, save, paywall, refresh usage, update entry). `SignalCompletionAction`
  becomes `ClosureAction("SignalCompletion") { _ in subject.send() }`.
- **Presenting over UIKit.** ContactCapture's `ShowAuthenticationAction` presents from the top
  `UIViewController` because the camera is a UIKit screen the SwiftUI stack can't cover. That stays app code.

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

The piano app's `TranscribeFlowTests` do this (consent declined, the Mac's sign-in, buying pages twice
before a scan is covered, a refusal at the upload going back through the pages requirement).
