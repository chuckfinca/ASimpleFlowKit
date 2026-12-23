# ASimpleFlowKit

[![Tests](https://github.com/chuckfinca/ASimpleFlowKit/actions/workflows/tests.yml/badge.svg)](https://github.com/chuckfinca/ASimpleFlowKit/actions/workflows/tests.yml)

Multi-step flows for SwiftUI: agree, sign in, pay, upload, where any step can show a sheet, wait for the answer, or
stop the rest.

SwiftUI drops a sheet presented while another is still animating away, and has no way to wait for a person's answer.
This kit handles both, so a flow reads from top to bottom:

```swift
flow.enqueue([EnsureConsent(...), EnsureSignedIn(...), EnsureCredits(...), Upload(...)])
```

## Use it

Say what can be presented, and present it once, on the root view:

```swift
enum AppDestination: PresentableDestination {
    case consent(finish: @MainActor (Bool) -> Void)

    var id: String { "consent" }
    var presentationStyle: PresentationStyle { .sheet }
}

RootView()
    .presentModalStack(navigator) { destination in    // a NavigationCoordinator<AppDestination>
        switch destination {
        case .consent(let finish): ConsentSheet(onAnswer: finish)
        }
    }
```

A step is an `Action`. One that must be true before the rest can run is a `RequirementAction`: the kit repeats
`satisfy` until `isMet`.

```swift
struct EnsureConsent: RequirementAction {
    let name = "EnsureConsent"
    let account: Account
    let navigator: NavigationCoordinator<AppDestination>

    func isMet(in flow: FlowCoordinator<Upload>) async throws -> Bool {
        account.hasConsented
    }

    func satisfy(in flow: FlowCoordinator<Upload>) async throws {
        let agreed = try await navigator.presentAndAwaitResult { .consent(finish: $0) }
        guard agreed else { throw CancellationError() }
        account.hasConsented = true
    }
}
```

Then run the steps, with whatever state they share:

```swift
let flow = FlowCoordinator(context: Upload(), presentError: { alert.show($0) })
flow.enqueue([EnsureConsent(account: account, navigator: navigator), SendFile()])
```

- Swiping the sheet away, or throwing `CancellationError`, stops the flow quietly. Any other error reaches
  `presentError`.
- `flow.prioritize(_:)`, from inside a step, runs another step next.
- `navigator.dismissAndWait()` returns once the sheet has really gone.

## Test your flows

`FakeModalHost`, in `ASimpleFlowKitTesting`, stands in for SwiftUI and plays the person at the screen:

```swift
let host = FakeModalHost(navigator)
host.person = { destination in
    if case .consent(let finish) = destination { finish(false) }
}
await flow.waitUntilFinished()
XCTAssertEqual(host.presentedIDs, ["consent"])
```

## Install

Add `https://github.com/chuckfinca/ASimpleFlowKit` in Xcode, or in `Package.swift`:

```swift
.package(url: "https://github.com/chuckfinca/ASimpleFlowKit", .upToNextMinor(from: "0.1.1"))
```

Requires iOS 16 and Xcode 26. One sheet and one full-screen cover show at a time; a second sheet replaces the first.

[MIT](LICENSE)
