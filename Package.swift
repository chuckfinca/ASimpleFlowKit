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
    ],
    targets: [
        .target(
            name: "ASimpleFlowKit"),
        .testTarget(
            name: "ASimpleFlowKitTests",
            dependencies: ["ASimpleFlowKit"]),
    ]
)
