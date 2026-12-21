// swift-tools-version: 5.9
import PackageDescription

var products: [Product] = [.executable(name: "harnexit", targets: ["InventoryCLI"])]
var targets: [Target] = [
    .target(name: "SkillInventory"),

]
var cliDependencies: [Target.Dependency] = ["SkillInventory"]
var dependencies: [Package.Dependency] = []
#if os(macOS)
dependencies.append(.package(url: "https://github.com/jpsim/Yams.git", exact: "6.1.0"))
cliDependencies.append("HarnexitKit")
products.append(.executable(name: "HarnexitDesktop", targets: ["HarnexitApp"]))
targets += [
    .target(name: "HarnexitKit", dependencies: ["SkillInventory", "Yams"]),
    .executableTarget(name: "HarnexitApp", dependencies: ["HarnexitKit"]),
    .testTarget(name: "HarnexitKitTests", dependencies: ["HarnexitKit"]),
    .testTarget(name: "PreviewTests", dependencies: ["HarnexitApp", "HarnexitKit"]),
    .testTarget(name: "PerformanceTests", dependencies: ["HarnexitApp", "HarnexitKit"]),
]
#endif
targets.append(.executableTarget(name: "InventoryCLI", dependencies: cliDependencies))
let package = Package(name: "Harnexit", platforms: [.macOS(.v14)], products: products, dependencies: dependencies, targets: targets)
