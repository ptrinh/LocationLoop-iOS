// swift-tools-version: 5.9
import PackageDescription

// Logic without UIKit, CoreLocation or the device library, so it also builds and
// runs its tests on macOS and Linux: swift test --package-path Packages/LoopCore
let package = Package(
    name: "LoopCore",
    platforms: [.iOS("17.4"), .macOS(.v14)],
    products: [.library(name: "LoopCore", targets: ["LoopCore"])],
    targets: [
        .target(name: "LoopCore"),
        .testTarget(name: "LoopCoreTests", dependencies: ["LoopCore"]),
    ]
)
