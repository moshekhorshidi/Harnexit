import Foundation

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

public enum SkillRoot: String, CaseIterable, Codable {
  case claude = ".claude"
  case cursor = ".cursor"
  case shared = ".agents"
  case legacyCodex = ".codex"
  case opencode = ".config/opencode"
  case gemini = ".gemini"
  case antigravity = ".gemini/config"
}

public enum Harness: String, CaseIterable, Codable, Identifiable {
  case claude = "Claude Code"
  case cursor = "Cursor"
  case codex = "Codex"
  case antigravity = "Antigravity"
  case opencode = "OpenCode"
  case gemini = "Gemini CLI (legacy)"
  public var id: Self { self }
  public var readRoots: [SkillRoot] {
    switch self {
    case .claude: return [.claude]
    case .codex: return [.shared]
    case .opencode: return [.opencode, .shared, .claude]
    case .gemini: return [.gemini, .shared]
    case .antigravity: return [.antigravity]
    case .cursor: return [.cursor, .shared, .claude, .legacyCodex]
    }
  }
  public var writeRoot: SkillRoot { self == .cursor ? .shared : readRoots[0] }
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
      let value = Self.allCases.first(where: {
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

public struct SkillLocation: Codable, Hashable, Identifiable {
  public let root: SkillRoot
  public let path: String
  public let linked: Bool
  public var name: String { String(path.split(separator: "/").last!) }
  public var id: String { root.rawValue + "/skills/" + path }
}
public struct Installation: Identifiable, Encodable {
  public var id: Harness { harness }
  public let harness: Harness
  public let present: Bool
  public let nativePresent: Bool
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

package func discover(home: Directory) throws -> [Installation] {
  var found = [SkillRoot: [SkillLocation]]()
  for root in SkillRoot.allCases {
    guard let folder = try skillDirectory(home, root) else { continue }
    var entries = [SkillLocation]()
    var inspected = 0
    func walk(_ dir: Directory, prefix: String, depth: Int) throws {
      guard depth < 12 else { throw HubError("Too many nested groups in " + root.rawValue) }
      for name in try dir.names(limit: 4096, skipUnusable: true) where !name.hasPrefix(".") {
        inspected += 1
        guard inspected <= 8192 else {
          throw HubError("Skill inventory exceeds the limit in " + root.rawValue)
        }
        let path = prefix + name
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
            try walk(child, prefix: path + "/", depth: depth + 1)
          }
        }
      }
    }
    try walk(folder, prefix: "", depth: 0)
    found[root] = entries
  }
  return Harness.allCases.map { harness in
    let skills = harness.readRoots.flatMap { found[$0] ?? [] }.filter {
      harness == .cursor || harness == .opencode || !$0.path.contains("/")
    }
    return Installation(
      harness: harness, present: harness.readRoots.contains { found[$0] != nil },
      nativePresent: found[harness.readRoots[0]] != nil, skills: skills)
  }
}
