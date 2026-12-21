import Foundation

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

public enum SkillRoot: String, CaseIterable, Codable, Sendable {
  case claude = ".claude"
  case cursor = ".cursor"
  case shared = ".agents"
  case legacyCodex = ".codex"
  case opencode = ".config/opencode"
  case opencodeProject = ".opencode"
  case pi = ".pi"
  case piHome = ".pi/agent"
  case copilot = ".github"
  case copilotHome = ".copilot"
  case gemini = ".gemini"
  case antigravityCLI = ".gemini/antigravity-cli"
  case antigravityIDE = ".gemini/antigravity"
  case antigravity = ".gemini/config"
}

public enum Harness: String, CaseIterable, Codable, Identifiable, Sendable {
  case claude = "Claude Code"
  case cursor = "Cursor"
  case codex = "Codex"
  case antigravity = "Antigravity"
  case antigravityCLI = "Antigravity CLI"
  case antigravityIDE = "Antigravity IDE"
  case opencode = "OpenCode"
  case gemini = "Gemini CLI (legacy)"
  case pi = "Pi"
  case copilot = "GitHub Copilot"

  // Retired identifiers remain decodable for recovery and the v2 CLI protocol.
  public static let allCases: [Harness] = [
    .claude, .cursor, .codex, .antigravity, .antigravityCLI, .opencode, .pi, .copilot,
  ]
  static let legacy: [Harness] = [.claude, .cursor, .codex, .antigravity, .opencode, .gemini]
  public var id: Self { self }
  public var readRoots: [SkillRoot] {
    switch self {
    case .claude: return [.claude]
    case .codex: return [.shared]
    case .opencode: return [.opencode, .opencodeProject, .shared, .claude]
    case .pi: return [.pi, .piHome, .shared]
    case .copilot: return [.copilot, .copilotHome, .shared, .claude]
    case .gemini: return [.gemini, .shared]
    case .antigravity: return [.antigravity, .shared]
    case .antigravityCLI: return [.antigravity, .shared, .antigravityCLI, .gemini]
    case .antigravityIDE: return [.antigravity, .antigravityIDE]
    case .cursor: return [.cursor, .shared, .claude, .legacyCodex]
    }
  }
  package func roots(in directory: Directory) -> [SkillRoot] {
    // Standalone copies of home directories may also be opened as workspaces.
    func personal(_ root: SkillRoot, project: SkillRoot) -> Bool {
      if directory.isUserHome { return true }
      if (try? directory.info(".git")) != nil { return false }
      return (try? baseDirectory(directory, root)) != nil
        && (try? skillDirectory(directory, project)) == nil
    }
    switch self {
    case .pi: return [personal(.piHome, project: .pi) ? .piHome : .pi, .shared]
    case .copilot:
      return personal(.copilotHome, project: .copilot)
        ? [.copilotHome, .shared] : [.copilot, .shared, .claude]
    case .opencode:
      return [
        personal(.opencode, project: .opencodeProject) ? .opencode : .opencodeProject, .shared,
        .claude,
      ]
    default: return readRoots
    }
  }
  package func owns(_ root: SkillRoot) -> Bool {
    root == readRoots[0] || (self == .opencode && root == .opencodeProject)
      || (self == .pi && root == .piHome) || (self == .copilot && root == .copilotHome)
  }
  public var stableID: String { String(describing: self) }
  public init(from decoder: Decoder) throws {
    if let name = try? decoder.singleValueContainer().decode(String.self),
      let value = Self(rawValue: name)
    {
      self = value
      return
    }
    struct Legacy: Decodable {
      let id: String
      let base: String
    }
    let record = try Legacy(from: decoder)
    guard
      let value = (Self.allCases + [.gemini, .antigravityIDE]).first(where: {
        $0.stableID == record.id && $0.readRoots[0].rawValue == record.base
      })
    else { throw HubError("Unsupported journal harness.") }
    self = value
  }
  public func encode(to encoder: Encoder) throws {
    var value = encoder.singleValueContainer()
    try value.encode(rawValue)
  }
}

public struct SkillLocation: Codable, Hashable, Identifiable, Sendable {
  public let root: SkillRoot
  public let path: String
  public let linked: Bool
  public var name: String { String(path.split(separator: "/").last!) }
  public var id: String { root.rawValue + "/skills/" + path }
}
public struct InventoryIssue: Encodable, Hashable, Sendable {
  public let root: SkillRoot
  public let path: String
  public let message: String
}

public struct Installation: Identifiable, Encodable, Sendable {
  public var id: Harness { harness }
  public let harness: Harness
  public let present: Bool
  public let nativePresent: Bool
  public let roots: [SkillRoot]
  public let issues: [InventoryIssue]
  public let skills: [SkillLocation]
  public var uniqueCount: Int { Set(skills.map(\.name)).count }
}

package func baseDirectory(_ home: Directory, _ root: SkillRoot, create: Bool = false) throws
  -> Directory?
{
  var dir = home
  for part in root.rawValue.split(separator: "/").map(String.init) {
    if try !create && dir.info(part) == nil { return nil }
    dir = try dir.child(part, create: create)
  }
  return dir
}

package func skillDirectory(_ home: Directory, _ root: SkillRoot, create: Bool = false) throws
  -> Directory?
{
  guard let base = try baseDirectory(home, root, create: create) else { return nil }
  if try !create && base.info("skills") == nil { return nil }
  return try base.child("skills", create: create)
}

public func discover(home: URL) throws -> [Installation] {
  try discover(home: Directory(home: home))
}

public func legacyInventory(home: URL) throws -> [Installation] {
  try discover(home: Directory(home: home), legacy: true)
}

package func discover(home: Directory, legacy: Bool = false) throws
  -> [Installation]
{
  var found = [SkillRoot: [SkillLocation]]()
  var issues = [SkillRoot: [InventoryIssue]]()
  let harnesses = legacy ? Harness.legacy : Harness.allCases
  let adapters = harnesses.map { ($0, legacy ? [$0.readRoots[0]] : $0.roots(in: home)) }
  for root in Set(adapters.flatMap({ $0.1 })) {
    let basePath = root.rawValue + "/skills"
    var warnings = [InventoryIssue]()
    func record(_ path: String, _ message: String) {
      if warnings.count < 16 {
        warnings.append(.init(root: root, path: path, message: message))
      } else if warnings.count == 16 {
        warnings.append(.init(root: root, path: basePath, message: "Additional warnings omitted."))
      }
    }
    var entries = [SkillLocation]()
    var remaining = 8192
    func walk(_ dir: Directory, prefix: String, depth: Int) {
      let relative = prefix.isEmpty ? basePath : basePath + "/" + prefix
      guard depth < 12 else {
        record(relative, "Skipped at the directory depth limit.")
        return
      }
      do {
        let listing = try dir.listing(limit: remaining, partial: true)
        remaining -= listing.inspected
        if listing.truncated { record(relative, "Inventory entry limit reached.") }
        for name in listing.names where !name.hasPrefix(".") {
          let path = prefix.isEmpty ? name : prefix + "/" + name
          do {
            let kind = try dir.info(name).map { $0.st_mode & 0o170000 }
            if kind == 0o120000 {
              entries.append(.init(root: root, path: path, linked: true))
            } else if kind == 0o040000 {
              let child = try dir.child(name)
              if let manifest = try child.info("SKILL.md") {
                let type = manifest.st_mode & 0o170000
                if type == 0o100000 || type == 0o120000 {
                  entries.append(.init(root: root, path: path, linked: type == 0o120000))
                }
              } else {
                walk(child, prefix: path, depth: depth + 1)
              }
            }
          } catch { record(basePath + "/" + path, error.localizedDescription) }
        }
      } catch { record(relative, error.localizedDescription) }
    }
    do {
      if let folder = try skillDirectory(home, root) {
        walk(folder, prefix: "", depth: 0)
        found[root] = entries
      }
    } catch { record(basePath, error.localizedDescription) }
    issues[root] = warnings
  }
  return adapters.map { harness, roots in
    let skills = roots.flatMap { found[$0] ?? [] }.filter {
      harness == .cursor || harness == .opencode || harness == .pi || !$0.path.contains("/")
    }
    return Installation(
      harness: harness, present: roots.contains { found[$0] != nil },
      nativePresent: found[roots[0]] != nil, roots: roots,
      issues: roots.flatMap { issues[$0] ?? [] }, skills: skills)
  }
}
