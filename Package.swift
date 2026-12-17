// swift-tools-version: 6.0
// 6.0, as ASimpleCameraKit: every target builds in the Swift 6 language mode, so strict concurrency
// checking gives errors, not warnings. Needs Xcode 16 or later.

import PackageDescription

let package = Package(
    name: "ASimpleFlowKit",
    platforms: [
        .iOS(.v16),
        // Only so `swift test` runs on a Mac. The SwiftUI host (`presentModalStack`) is iOS only.
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "ASimpleFlowKit",
            targets: ["ASimpleFlowKit"]),
        // For an app's unit tests: `FakeModalHost` stands in for SwiftUI, so a flow's real actions can be tested.
        .library(
            name: "ASimpleFlowKitTesting",
            targets: ["ASimpleFlowKitTesting"]),
    ],
    targets: [
        .target(
            name: "ASimpleFlowKit"),
        .target(
            name: "ASimpleFlowKitTesting",
            dependencies: ["ASimpleFlowKit"]),
        .testTarget(
            name: "ASimpleFlowKitTests",
            dependencies: ["ASimpleFlowKit", "ASimpleFlowKitTesting"]),
    ]
)
