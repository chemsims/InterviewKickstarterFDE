// swift-tools-version: 6.0
// AlarmCore: the app's scheduling brain, in plain Swift (Foundation only) so it
// builds and is unit-tested on Linux as well as on Apple platforms. The iOS app
// target maps SwiftData models to these value types and plugs AlarmKit /
// UserNotifications in behind `AlertBackend`.
import PackageDescription

let package = Package(
    name: "AlarmCore",
    platforms: [.iOS("26.0"), .macOS(.v14)],
    products: [.library(name: "AlarmCore", targets: ["AlarmCore"])],
    targets: [
        .target(name: "AlarmCore"),
        .testTarget(name: "AlarmCoreTests", dependencies: ["AlarmCore"]),
    ]
)
