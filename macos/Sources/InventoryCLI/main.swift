import Foundation
import SkillInventory

#if canImport(HarnexitKit)
  import HarnexitKit
#endif

/// Names, paths and messages come from files or servers. Keep them from controlling the terminal.
func show(_ text: String) { print(revealingHidden(text)) }
func warn(_ text: String) {
  FileHandle.standardError.write(Data((revealingHidden(text) + "\n").utf8))
}

let args = Array(CommandLine.arguments.dropFirst())
let tool = URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent
var usage = """
  Usage: \(tool) discover [--json|--null] <inventory-root>
         \(tool) context [--json] <home-or-project>
  """
#if canImport(HarnexitKit)
  usage += """

           \(tool) app
           \(tool) health [--check] <workspace> (alias: doctor)
           \(tool) sync --dry-run <harness-id> <skill> <workspace>
           \(tool) mcp render <claude|cursor|codex|pi|copilot|opencode|antigravity|antigravityCLI> <server-name> <https-url>
           \(tool) mcp test <https-url>
    """
#endif
if args.isEmpty || args == ["--help"] || args == ["-h"] {
  print(usage)
  exit(0)
}
if args == ["--version"] || args == ["-V"] {
  print("harnexit " + HarnexitVersion.current)
  exit(0)
}
#if canImport(HarnexitKit)
  // Opens the Harnexit window. The CLI ships inside Harnexit.app/Contents/Helpers,
  // so a linked `harnexit` opens the app it belongs to. A standalone build opens
  // the installed app by bundle identifier.
  if args == ["app"] {
    let bundle = Bundle.main.executableURL?.resolvingSymlinksInPath()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let opener = Process()
    opener.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    opener.arguments =
      bundle?.pathExtension == "app"
      ? [bundle!.path] : ["-b", "io.github.moshekhorshidi.harnesshub"]
    // terminationStatus is only valid after a successful launch.
    let launched = (try? opener.run()) != nil
    if launched { opener.waitUntilExit() }
    guard launched, opener.terminationStatus == 0 else {
      FileHandle.standardError.write(
        Data("Harnexit.app wasn't found. Install it in /Applications, then try again.\n".utf8))
      exit(1)
    }
    exit(0)
  }
  // Exit 0 when the server accepted an MCP session, 1 otherwise.
  if args.count == 3, Array(args.prefix(2)) == ["mcp", "test"] {
    let report = MCPProbe().checkAndWait(endpoint: args[2])
    for line in report.lines { show(line) }
    exit(report.outcome == .connected ? 0 : 1)
  }
  do {
    if ["health", "doctor"].contains(args[0]) {
      let check = args.count == 3 && args[1] == "--check"
      guard args.count == 2 || check, let path = args.last, !path.hasPrefix("-"), !path.isEmpty
      else {
        throw HubError("Usage: harnexit health [--check] <workspace>")
      }
      let home = URL(fileURLWithPath: path)
      let rows = try discover(home: home)
      let report = try WorkspaceDoctor.scan(
        home: home, installations: rows,
        context: discoverContext(home: home, installations: rows))
      print(report.summary)
      if check && report.needsAttention { exit(2) }
      exit(0)
    }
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
      show(plan.notice ?? (plan.root.rawValue + "/skills/" + plan.name))
      if let warning = plan.overlapWarning { show("Confirmation required. " + warning) }
      for change in plan.changes { show(change) }
      exit(0)
    }
  } catch {
    warn(error.localizedDescription)
    exit(1)
  }
#endif
if args.first == "context", args.count == 2 || (args.count == 3 && args[1] == "--json") {
  do {
    let found = try discoverContext(home: URL(fileURLWithPath: args.last!))
    if args.count == 3 {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      print(String(decoding: try encoder.encode(found), as: UTF8.self))
    } else {
      for issue in found.issues {
        warn("Partial inventory at " + issue.path + ". " + issue.message)
      }
      for kind in ContextKind.allCases {
        let items = found.items.filter { $0.kind == kind }
        print("\(kind.title): \(items.count)")
        for item in items {
          let readers = item.readers.map(\.rawValue).joined(separator: ", ")
          show("  \(item.name)  \(item.path)" + (readers.isEmpty ? "" : "  [\(readers)]"))
        }
      }
    }
    exit(0)
  } catch {
    warn(error.localizedDescription)
    exit(1)
  }
}
guard args.first == "discover",
  args.count == 2 || (args.count == 3 && ["--json", "--null"].contains(args[1]))
else {
  FileHandle.standardError.write(Data((usage + "\n").utf8))
  exit(2)
}
do {
  let folder = URL(fileURLWithPath: args.last!)
  let rows =
    try args.count == 3 && args[1] == "--null"
    ? legacyInventory(home: folder) : discover(home: folder)
  if !args.contains("--json") {
    var reported = Set<InventoryIssue>()
    for issue in rows.flatMap(\.issues) where reported.insert(issue).inserted {
      warn("Partial inventory at " + issue.path + ". " + issue.message)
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
    for row in rows {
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
      for item in row.skills { show("  \(item.id)" + (item.linked ? " (linked, unmanaged)" : "")) }
    }
  }
} catch {
  warn(error.localizedDescription)
  exit(1)
}
