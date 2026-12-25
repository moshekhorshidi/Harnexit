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
    case skipped = "Incomplete checks"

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
      case .skipped: return "Check access, links, file size and discovery limits, then scan again."
      }
    }
  }
  public struct Finding: Sendable, Hashable {
    public let category: Category
    public let path: String
    public let detail: String
  }
  public private(set) var findings = [Finding]()
  public private(set) var skills = 0
  public private(set) var inspected = 0
  public private(set) var servers = 0

  // Export only fixed labels and counts. Never serialize a finding or its path.
  public var summary: String {
    ([
      "Harnexit " + HarnexitVersion.current, "Skills: \(skills)", "Files inspected: \(inspected)",
      "MCP entries: \(servers)",
    ]
      + Category.allCases.map { kind in
        kind.rawValue + ": " + String(findings.filter { $0.category == kind }.count)
      }).joined(separator: "\n")
  }

  public static func scan(home: URL, installations: [Installation], context: ContextInventory)
    throws -> Self
  {
    var report = Self()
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
    for prefix in ["", ".codex/"]
    where paths.contains(prefix + "AGENTS.md") && paths.contains(prefix + "AGENTS.override.md") {
      record(.override, prefix + "AGENTS.md", "Overridden for Codex")
    }
    var configs = Dictionary(
      MCPTarget.allCases.map { ($0.configurationPath, $0) }, uniquingKeysWith: { a, _ in a })
    configs["opencode.jsonc"] = .opencode
    configs[".github/mcp.json"] = .copilot
    let links = try NSRegularExpression(pattern: #"\]\(([^()\s]+)\)"#)
    var budget = 64 * 1024 * 1024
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
    report.findings = issues.sorted {
      ($0.category.rawValue, $0.path, $0.detail) < ($1.category.rawValue, $1.path, $1.detail)
    }
    return report
  }
}
