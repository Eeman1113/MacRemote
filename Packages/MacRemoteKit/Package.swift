// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MacRemoteKit",
    platforms: [.iOS("26.1"), .macOS(.v26)],
    products: [
        .library(name: "MacRemoteKit", targets: ["MacRemoteKit"]),
    ],
    targets: [
        .target(name: "MacRemoteKit"),
        .testTarget(name: "MacRemoteKitTests", dependencies: ["MacRemoteKit"]),
    ]
)
