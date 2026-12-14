// swift-tools-version: 5.9
import PackageDescription

var products: [Product] = [.executable(name: "mk-skill-ledger", targets: ["InventoryCLI"])]
var targets: [Target] = [
    .target(name: "SkillInventory"),

]
var cliDependencies: [Target.Dependency] = ["SkillInventory"]
var dependencies: [Package.Dependency] = []
#if os(macOS)
dependencies.append(.package(url: "https://github.com/jpsim/Yams.git", exact: "6.1.0"))
cliDependencies.append("HubKit")
products.append(.executable(name: "MKSkillLedger", targets: ["HubApp"]))
targets += [
    .target(name: "HubKit", dependencies: ["SkillInventory", "Yams"]),
    .executableTarget(name: "HubApp", dependencies: ["HubKit"]),
    .testTarget(name: "HubKitTests", dependencies: ["HubKit"]),
    .testTarget(name: "PreviewTests", dependencies: ["HubApp", "HubKit"]),
]
#endif
targets.append(.executableTarget(name: "InventoryCLI", dependencies: cliDependencies))
let package = Package(name: "MKSkillLedger", platforms: [.macOS(.v14)], products: products, dependencies: dependencies, targets: targets)
