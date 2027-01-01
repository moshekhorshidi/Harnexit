import Foundation
import SkillInventory

public struct WorkspaceDoctor: Sendable {
  public enum Category: String, CaseIterable, Sendable {
    case credentials = "Possible credentials"
    case invalid = "Invalid configuration"
    case missing = "Missing files"
    case override = "Instruction overrides"
    case duplicate = "Duplicate skills"
    case manual = "Manual review"
    case unenforced = "Instructions without a permission rule"
    case skipped = "Incomplete checks"

    public var priority: Priority {
      switch self {
      case .credentials, .invalid: return .critical
      case .missing, .override, .duplicate, .skipped: return .warning
      case .manual, .unenforced: return .hint
      }
    }

    public var impact: String {
      switch self {
      case .credentials:
        return "Sharing this file could expose a credential. The match may be a placeholder."
      case .invalid: return "An agent may fail to load these settings."
      case .missing: return "An agent may be missing part of its instructions."
      case .override: return "Codex may skip this file in favor of the override in the same folder."
      case .duplicate: return "Agents may use different instructions for the same skill name."
      case .manual: return "The server may use a configuration the form cannot represent."
      case .unenforced: return "A written instruction alone cannot block a tool call."
      case .skipped: return "Part of this workspace could not be checked."
      }
    }

    public var advice: String {
      switch self {
      case .credentials:
        return
          "Review locally before sharing. Replace real secrets with environment references and rotate exposed credentials."
      case .invalid:
        return "Check the syntax and server address. Use the editor to preview a correction."
      case .missing: return "Check the relative path or restore the missing file."
      case .override:
        return "Codex prefers AGENTS.override.md. Compare the instructions before combining them."
      case .duplicate:
        return "Several folders contain this skill name. Compare their contents before syncing."
      case .manual:
        return "Review this configuration manually. It may use options outside the server form."
      case .unenforced:
        return
          "Instructions guide an agent but don't stop it. To block an action, add a deny or ask rule in the tool's permission settings. This is a word match, so check the rules yourself."
      case .skipped: return "Check access, links, file size and discovery limits, then scan again."
      }
    }
  }
  public enum Priority: Int, CaseIterable, Sendable {
    case critical, warning, hint
    public var label: String {
      switch self {
      case .critical: return "Critical"
      case .warning: return "Warning"
      case .hint: return "Hint"
      }
    }
  }
  public var priority: Priority? { findings.first?.category.priority }
  public var needsAttention: Bool { priority == .critical || priority == .warning }

  public struct Finding: Sendable, Hashable {
    public let category: Category
    public let path: String
    public let detail: String
  }
  public private(set) var findings = [Finding]()
  static let scanByteLimit = 64 * 1024 * 1024
  public private(set) var repairPaths = [String]()
  public private(set) var skills = 0
  public private(set) var inspected = 0
  public private(set) var servers = 0
  /// Settings an administrator installed for this Mac, which override the workspace's.
  public private(set) var managed = [ManagedSettings.File]()

  // Export only fixed labels and counts. Never serialize a finding or its path.
  public var summary: String {
    ([
      "Harnexit " + HarnexitVersion.current, "Skills: \(skills)", "Files inspected: \(inspected)",
      "MCP entries: \(servers)", "Managed files: \(managed.count)",
    ]
      + Category.allCases.map { kind in
        kind.rawValue + ": " + String(findings.filter { $0.category == kind }.count)
      }).joined(separator: "\n")
  }

  public static func scan(
    home: URL, installations: [Installation], context: ContextInventory,
    managedRoot: URL = URL(fileURLWithPath: "/")
  ) throws -> Self {
    var report = Self()
    report.managed = ManagedSettings.scan(root: managedRoot)
    var issues = Set<Finding>()
    func record(_ kind: Category, _ path: String, _ detail: String = "") {
      issues.insert(Finding(category: kind, path: path, detail: detail))
    }
    let root = try Directory(home: home)
    let skills = Set(installations.flatMap(\.skills))
    report.skills = skills.count
    for issue in installations.flatMap(\.issues) { record(.skipped, issue.path) }
    for issue in context.issues { record(.skipped, issue.path) }
    for group in Dictionary(grouping: skills, by: { $0.name.lowercased() }).values
    where group.count > 1 {
      for skill in group { record(.duplicate, skill.id + "/SKILL.md", "\(group.count) locations") }
    }
    var paths = Set(context.items.filter { !$0.isFolder }.map(\.path))
    for skill in skills {
      if skill.linked {
        record(.skipped, skill.id, "Linked skill")
      } else {
        paths.insert(skill.id + "/SKILL.md")
      }
    }
    for path in paths where path == "AGENTS.md" || path.hasSuffix("/AGENTS.md") {
      let override = String(path.dropLast("AGENTS.md".count)) + "AGENTS.override.md"
      if paths.contains(override) { record(.override, path, "Overridden for Codex") }
    }
    var configs = Dictionary(
      MCPTarget.allCases.map { ($0.configurationPath, $0) }, uniquingKeysWith: { a, _ in a })
    configs["opencode.jsonc"] = .opencode
    configs[".github/mcp.json"] = .copilot
    let links = try NSRegularExpression(pattern: #"\]\(([^()\s]+)\)"#)
    // Instruction and permission files, kept to compare once all are read.
    let instructions = context.items.filter { $0.kind == .instructions && !$0.linked }
    let rules = context.items.filter {
      !$0.linked && ($0.kind == .permissions || ($0.kind == .rules && $0.path.hasSuffix(".rules")))
    }
    let compared = Set((instructions + rules).map(\.path))
    var texts = [String: String]()
    var repairCandidates = Set<String>()
    var budget = scanByteLimit
    var references = 2000
    let ordered = configs.keys.sorted() + paths.subtracting(configs.keys).sorted()
    for (index, path) in ordered.enumerated() {
      try Task.checkCancellation()
      guard index < 20000, budget > 0 else {
        record(.skipped, "Scan limit reached", "\(ordered.count - index) paths remaining")
        break
      }
      do {
        guard let data = try ContextShare.fileData(root, path, limit: min(budget, 1_048_576)) else {
          if paths.contains(path) { record(.missing, path) }
          continue
        }
        budget -= data.count
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
          record(.skipped, path)
          continue
        }
        report.inspected += 1
        if data.count <= RepairSession.limit { repairCandidates.insert(path) }
        if compared.contains(path) { texts[path] = text }
        do { try ShareSafety.check(text, location: "") } catch { record(.credentials, path) }
        do { try ContextShare.validate(path: path, text: text) } catch {
          record(.invalid, path)
          continue
        }
        if let target = configs[path] {
          let file = ServerFile(target: target, path: path, text: text)
          report.servers += file.entries.count
          if file.manual { record(.manual, path) }
          for address in file.entries.values where MCPConfig.endpointComponents(address) == nil {
            record(.manual, path, "Review transport or endpoint")
          }
        }
        guard path.lowercased().hasSuffix(".md") else { continue }
        let base = (path as NSString).deletingLastPathComponent
        links.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) {
          match, _, stop in
          guard let match, let range = Range(match.range(at: 1), in: text) else { return }
          let raw = String(text[range].prefix { $0 != "#" && $0 != "?" })
          guard !raw.isEmpty, !raw.contains(":"), !raw.hasPrefix("/"), !raw.contains("%"),
            !raw.hasSuffix("/")
          else { return }
          guard references > 0 else {
            record(.skipped, "Link check limit reached")
            stop.pointee = true
            return
          }
          references -= 1
          var parts = base.split(separator: "/").map(String.init)
          for part in raw.split(separator: "/") {
            if part == ".." {
              guard !parts.isEmpty else { return }
              parts.removeLast()
            } else if part != "." {
              parts.append(String(part))
            }
          }
          guard let last = parts.popLast() else { return }
          do {
            var dir = root
            for part in parts {
              guard try dir.info(part) != nil else {
                record(.missing, path, "Local link to \(raw)")
                return
              }
              dir = try dir.child(part)
            }
            if try dir.info(last) == nil { record(.missing, path, "Local link to \(raw)") }
          } catch { record(.skipped, path, "Cannot check a local link") }
        }
      } catch { record(.skipped, path) }
    }
    for item in instructions where !item.readers.isEmpty {
      try Task.checkCancellation()
      guard let text = texts[item.path] else { continue }
      let actions = restrictions(text)
      guard !actions.isEmpty else { continue }
      let settings = rules.filter { !Set($0.readers).isDisjoint(with: item.readers) }
        .compactMap { texts[$0.path]?.lowercased() }
      // Whole words only: "rm" is inside "permissions".
      let missing = actions.filter { action in
        !settings.contains { text in
          text.ranges(of: action).contains { range in
            (range.lowerBound == text.startIndex
              || !text[text.index(before: range.lowerBound)].isLetter)
              && (range.upperBound == text.endIndex || !text[range.upperBound].isLetter)
          }
        }
      }
      if !missing.isEmpty {
        record(
          .unenforced, item.path,
          "Says not to " + missing.joined(separator: ", ")
            + ", but no permission rule for its tools mentions "
            + (missing.count == 1 ? "it." : "them."))
      }
    }
    report.findings = issues.sorted {
      if $0.category.priority != $1.category.priority {
        return $0.category.priority.rawValue < $1.category.priority.rawValue
      }
      return ($0.category.rawValue, $0.path, $0.detail) < ($1.category.rawValue, $1.path, $1.detail)
    }
    report.repairPaths = report.eligiblePaths(repairCandidates)
    return report
  }

  /// Actions an instruction file tells agents not to take, such as "Never
  /// push to main", as the word a permission rule would contain.
  static func restrictions(_ text: String) -> [String] {
    let pattern =
      #/(?i)\b(?:never|do not|don't|must not|mustn't|should not|shouldn't)\b[^.\n]{0,50}?\b(force[- ]push|push|deploy|publish|delete|rm|drop|merge|curl|wget|sudo)\b/#
    var found = [String]()
    for match in text.matches(of: pattern) {
      var action = match.output.1.lowercased()
      if action.hasPrefix("force") { action = "push" }
      if !found.contains(action) { found.append(action) }
      if found.count == 4 { break }
    }
    return found
  }
}
