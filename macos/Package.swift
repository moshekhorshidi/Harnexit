// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "HarnessHub",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "HarnessHub", targets: ["HubApp"])],
    targets: [
        .target(name: "HubKit"),
        .executableTarget(name: "HubApp", dependencies: ["HubKit"]),
        .testTarget(name: "HubKitTests", dependencies: ["HubKit"])
    ]
)
