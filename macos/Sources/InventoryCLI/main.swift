import Foundation
import SkillInventory

#if canImport(HarnexitKit)
  import HarnexitKit
#endif

let args = Array(CommandLine.arguments.dropFirst())
let usage =
  "Usage: " + URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent
  + " discover [--json|--null] <inventory-root>"
if args.isEmpty || args == ["--help"] || args == ["-h"] {
  print(usage)
  exit(0)
}
if args == ["--version"] || args == ["-V"] {
  print("harnexit 0.3.0-alpha.1")
  exit(0)
}
#if canImport(HarnexitKit)
  do {
    if args.count == 5, Array(args.prefix(2)) == ["mcp", "render"],
      let target = MCPTarget.allCases.first(where: { String(describing: $0) == args[2] })
    {
      print(try MCPConfig(target: target, name: args[3], endpoint: args[4]).text, terminator: "")
      exit(0)
    }
    if args.count == 5, Array(args.prefix(2)) == ["sync", "--dry-run"],
      let harness = Harness.allCases.first(where: { $0.stableID == args[2] })
    {
      let plan = try Library.reviewSync(
        home: URL(fileURLWithPath: args[4]), name: args[3], harness: harness)
      print(plan.notice ?? (plan.root.rawValue + "/skills/" + plan.name))
      if let warning = plan.overlapWarning { print("Confirmation required. " + warning) }
      for change in plan.changes { print(change) }
      exit(0)
    }
  } catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
  }
#endif
guard args.first == "discover",
  args.count == 2 || (args.count == 3 && ["--json", "--null"].contains(args[1]))
else {
  FileHandle.standardError.write(Data((usage + "\n").utf8))
  exit(2)
}
do {
  let rows = try discover(home: URL(fileURLWithPath: args.last!))
  if !args.contains("--json") {
    var reported = Set<InventoryIssue>()
    for issue in rows.flatMap(\.issues) where reported.insert(issue).inserted {
      FileHandle.standardError.write(
        Data(("Partial inventory at " + issue.path + ". " + issue.message + "\n").utf8))
    }
  }
  if args.count == 3 && args[1] == "--json" {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(decoding: try encoder.encode(rows), as: UTF8.self))
  } else if args.count == 3 {
    func field(_ value: String) { FileHandle.standardOutput.write(Data((value + "\0").utf8)) }
    field("harness-hub-inventory")
    field("2")
    // Version 2 consumers expect the six original adapter records.
    for row in rows where row.harness != .antigravityCLI && row.harness != .antigravityIDE {
      let native = row.harness.readRoots[0]
      for part in [
        "harness", row.harness.stableID, row.harness.rawValue, native.rawValue,
        row.nativePresent ? "present" : "absent",
      ] { field(part) }
      for skill in row.skills
      where skill.root == native && !skill.linked && !skill.path.contains("/") {
        field("skill")
        field(skill.name)
      }
    }
  } else {
    for row in rows {
      print("\(row.harness.rawValue): names=\(row.uniqueCount) entries=\(row.skills.count)")
      for item in row.skills { print("  \(item.id)" + (item.linked ? " (linked, unmanaged)" : "")) }
    }
  }
} catch {
  FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
  exit(1)
}
