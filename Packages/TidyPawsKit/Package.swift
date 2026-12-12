// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TidyPawsKit",
    platforms: [.macOS(.v14)],
    products: [
        // What TidyPaws' app, Helper, admin tool and command share: the rules, the safety checks and every tool's logic.
        .library(name: "TidyPawsKit", targets: ["TidyPawsKit"]),
        // How PuggleSoft's apps ask each other things. HealthyPaws, GuardDog and PMail keep a copy of its one file.
        .library(name: "PuggleLink", targets: ["PuggleLink"]),
        // Keeping the app up to date: shared by the app, the Helper and the update installer service.
        .library(name: "PuggleUpdate", targets: ["PuggleUpdate"]),
    ],
    targets: [
        .target(name: "TidyPawsKit", dependencies: ["PuggleLink", "PuggleUpdate"], resources: [.copy("Resources/Rules"), .copy("Resources/Casks")]),
        .target(name: "PuggleLink"),
        .target(name: "PuggleUpdate"),
        .testTarget(name: "TidyPawsKitTests", dependencies: ["TidyPawsKit", "PuggleLink"]),
        .testTarget(name: "PuggleUpdateTests", dependencies: ["PuggleUpdate"]),
    ]
)
