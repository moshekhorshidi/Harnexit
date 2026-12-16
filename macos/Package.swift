// swift-tools-version: 5.9
import PackageDescription

var products: [Product] = [.executable(name: "harnex", targets: ["InventoryCLI"])]
var targets: [Target] = [
    .target(name: "SkillInventory"),

]
var cliDependencies: [Target.Dependency] = ["SkillInventory"]
var dependencies: [Package.Dependency] = []
#if os(macOS)
dependencies.append(.package(url: "https://github.com/jpsim/Yams.git", exact: "6.1.0"))
cliDependencies.append("HarnexKit")
products.append(.executable(name: "HarnexDesktop", targets: ["HarnexApp"]))
targets += [
    .target(name: "HarnexKit", dependencies: ["SkillInventory", "Yams"]),
    .executableTarget(name: "HarnexApp", dependencies: ["HarnexKit"]),
    .testTarget(name: "HarnexKitTests", dependencies: ["HarnexKit"]),
    .testTarget(name: "PreviewTests", dependencies: ["HarnexApp", "HarnexKit"]),
]
#endif
targets.append(.executableTarget(name: "InventoryCLI", dependencies: cliDependencies))
let package = Package(name: "Harnex", platforms: [.macOS(.v14)], products: products, dependencies: dependencies, targets: targets)
