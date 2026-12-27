import Foundation

/// The kinds of context an agent loads besides its skills.
public enum ContextKind: String, CaseIterable, Codable, Identifiable, Sendable {
  case instructions, subagents, hooks, rules, commands, plugins, memory, permissions
  case scripts, assets, references
  public var id: Self { self }
  public var title: String {
    switch self {
    case .instructions: return "Instructions"
    case .subagents: return "Subagents"
    case .hooks: return "Hooks"
    case .rules: return "Rules"
    case .commands: return "Commands"
    case .plugins: return "Plugins"
    case .memory: return "Memory"
    case .permissions: return "Permissions"
    case .scripts: return "Scripts"
    case .assets: return "Assets"
    case .references: return "References"
    }
  }
  public var summary: String {
    switch self {
    case .instructions:
      return "Files an agent reads at the start of every session, such as AGENTS.md and CLAUDE.md."
    case .subagents: return "Specialist agents with their own prompt, tools and model."
    case .hooks: return "Commands that run automatically on events, such as before a tool call."
    case .rules:
      return
        "Smaller instructions, often applied only to matching files. Codex uses .rules files to allow or block shell commands."
    case .commands: return "Saved prompts you start with a slash."
    case .plugins:
      return "Installed bundles that can add skills, subagents, hooks and servers to an agent."
    case .memory: return "Notes an agent wrote for itself between sessions."
    case .permissions: return "What each agent may do without asking you."
    case .scripts: return "Programs bundled inside skills. An agent can run them."
    case .assets: return "Templates, images and other files bundled inside skills."
    case .references:
      return "Documents bundled inside skills. An agent loads them when it needs them."
    }
  }
  /// The subfolder of a skill that holds this kind.
  public var skillFolder: String? {
    switch self {
    case .scripts, .assets, .references: return rawValue
    default: return nil
    }
  }
}

/// One documented place where tools read context. Paths are relative to the
/// workspace, which is either a home folder or a project.
public struct ContextSource: Sendable {
  enum Form: Sendable {
    case file
    /// Files with these extensions, searched `depth` folders deep.
    case files([String], depth: Int)
    /// Subfolders that contain one of these manifests.
    case folders([String])
    /// The first of these keys found in a JSON, JSONC or TOML file.
    case keys([String])
    /// Every top-level entry of a JSON file.
    case entries
  }
  public let kind: ContextKind
  public let path: String
  public let readers: [Harness]
  let form: Form
  var note: String?

  init(
    _ kind: ContextKind, _ path: String, _ readers: [Harness], _ form: Form = .file,
    note: String? = nil
  ) {
    self.kind = kind
    self.path = path
    self.readers = readers
    self.form = form
    self.note = note
  }

  public var pattern: String {
    switch form {
    case .file, .entries: return path
    case .files(let types, let depth):
      return path + (depth > 0 ? "/**/*." : "/*.") + types.joined(separator: ", *.")
    case .folders(let manifests): return path + "/*/" + manifests[0]
    case .keys(let keys): return path + " (" + keys[0] + ")"
    }
  }

  static let google: [Harness] = [.antigravity, .antigravityCLI]

  /// Instruction files that also count in subfolders of a project. An agent
  /// reads one when it works in that folder or below it.
  public static let nestedNames = ["AGENTS.md", "AGENTS.override.md", "CLAUDE.md", "GEMINI.md"]
  /// Folders the subfolder search skips: hidden ones, which have their own
  /// sources, and dependencies or build output that no one edits.
  public static let skippedFolders: Set<String> = [
    "node_modules", "bower_components", "vendor", "Pods", "Carthage", "DerivedData", "build",
    "dist", "out", "target", "coverage", "venv", "__pycache__", "site-packages",
  ]
  static let codexPermissions = [
    "approval_policy", "sandbox_mode", "default_permissions", "approvals_reviewer",
    "sandbox_workspace_write", "permissions",
  ]

  /// Locations taken from each tool's documentation in December 2026. See
  /// docs/architecture.md for the links.
  public static let all: [ContextSource] = [
    .init(.instructions, ".github/copilot-instructions.md", [.copilot]),
    .init(.instructions, "AGENTS.md", [.codex, .cursor, .opencode, .pi, .copilot] + google),
    .init(.instructions, "AGENTS.override.md", [.codex], note: "Replaces AGENTS.md for Codex."),
    .init(.instructions, "CLAUDE.md", [.claude]),
    .init(.instructions, ".claude/CLAUDE.md", [.claude]),
    .init(
      .instructions, "CLAUDE.local.md", [.claude], note: "Personal. Keep it out of the repository."),
    .init(.instructions, "GEMINI.md", google),
    .init(.instructions, ".codex/AGENTS.md", [.codex]),
    .init(
      .instructions, ".codex/AGENTS.override.md", [.codex],
      note: "Replaces .codex/AGENTS.md for Codex."),
    .init(.instructions, ".config/opencode/AGENTS.md", [.opencode]),
    .init(.instructions, ".gemini/GEMINI.md", google),
    .init(.instructions, ".gemini/AGENTS.md", google),
    .init(.instructions, ".gemini/config/AGENTS.md", google),
    .init(.instructions, ".gemini/config/GEMINI.md", google),
    .init(.instructions, ".agents/AGENTS.md", google),
    .init(.instructions, ".agents/GEMINI.md", google),

    .init(.subagents, ".claude/agents", [.claude, .cursor], .files(["md"], depth: 4)),
    .init(.subagents, ".cursor/agents", [.cursor], .files(["md"], depth: 0)),
    .init(.subagents, ".codex/agents", [.codex], .files(["toml"], depth: 0)),
    .init(.subagents, ".opencode/agents", [.opencode], .files(["md"], depth: 4)),
    .init(.subagents, ".config/opencode/agents", [.opencode], .files(["md"], depth: 4)),
    .init(.subagents, ".agents/agents", google, .files(["md"], depth: 1)),
    .init(.subagents, ".gemini/config/agents", google, .files(["md"], depth: 1)),

    .init(.hooks, ".claude/settings.json", [.claude], .keys(["hooks"])),
    .init(.hooks, ".claude/settings.local.json", [.claude], .keys(["hooks"])),
    .init(.hooks, ".cursor/hooks.json", [.cursor], .keys(["hooks"])),
    .init(.hooks, ".codex/hooks.json", [.codex], .keys(["hooks"])),
    .init(.hooks, ".codex/config.toml", [.codex], .keys(["hooks"])),
    .init(.hooks, ".agents/hooks.json", google, .entries),
    .init(.hooks, ".gemini/config/hooks.json", google, .entries),

    .init(.rules, ".claude/rules", [.claude], .files(["md"], depth: 4)),
    .init(.rules, ".cursor/rules", [.cursor], .files(["mdc"], depth: 4)),
    .init(
      .rules, ".cursorrules", [.cursor],
      note: "Older single-file format. Cursor's current documentation no longer lists it."),
    .init(.rules, ".codex/rules", [.codex], .files(["rules"], depth: 0)),
    .init(.rules, ".agents/rules", google, .files(["md"], depth: 0)),
    .init(.rules, ".gemini/config/rules", google, .files(["md"], depth: 0)),

    .init(.commands, ".claude/commands", [.claude], .files(["md"], depth: 4)),
    .init(.commands, ".cursor/commands", [.cursor], .files(["md"], depth: 0)),
    .init(
      .commands, ".codex/prompts", [.codex], .files(["md"], depth: 0),
      note: "Codex recommends skills instead of custom prompts."),
    .init(.commands, ".opencode/commands", [.opencode], .files(["md"], depth: 4)),
    .init(.commands, ".config/opencode/commands", [.opencode], .files(["md"], depth: 4)),

    .init(.plugins, ".claude/settings.json", [.claude], .keys(["enabledPlugins"])),
    .init(.plugins, ".claude/settings.local.json", [.claude], .keys(["enabledPlugins"])),
    .init(
      .plugins, ".cursor/plugins/local", [.cursor],
      .folders([".cursor-plugin/plugin.json", "plugin.json"])),
    .init(.plugins, ".codex/config.toml", [.codex], .keys(["plugins"])),
    .init(.plugins, "opencode.json", [.opencode], .keys(["plugins", "plugin"])),
    .init(.plugins, "opencode.jsonc", [.opencode], .keys(["plugins", "plugin"])),
    .init(.plugins, ".opencode/opencode.json", [.opencode], .keys(["plugins", "plugin"])),
    .init(.plugins, ".config/opencode/opencode.json", [.opencode], .keys(["plugins", "plugin"])),
    .init(.plugins, ".config/opencode/opencode.jsonc", [.opencode], .keys(["plugins", "plugin"])),
    .init(.plugins, ".opencode/plugins", [.opencode], .files(["ts", "js"], depth: 0)),
    .init(.plugins, ".config/opencode/plugins", [.opencode], .files(["ts", "js"], depth: 0)),
    .init(
      .plugins, ".agents/plugins", google,
      .folders(["plugin.json", ".antigravity-plugin/plugin.json"])),
    .init(
      .plugins, ".gemini/config/plugins", google,
      .folders(["plugin.json", ".antigravity-plugin/plugin.json"])),

    .init(.memory, ".claude/projects/*/memory", [.claude], .files(["md"], depth: 1)),
    .init(.memory, ".claude/agent-memory", [.claude], .files(["md"], depth: 2)),
    .init(.memory, ".claude/agent-memory-local", [.claude], .files(["md"], depth: 2)),
    .init(.memory, ".codex/memories", [.codex], .files(["md"], depth: 2)),
    .init(.memory, ".codex/memories_v2", [.codex], .files(["md"], depth: 2)),

    .init(.permissions, ".claude/settings.json", [.claude], .keys(["permissions"])),
    .init(.permissions, ".claude/settings.local.json", [.claude], .keys(["permissions"])),
    .init(.permissions, ".cursor/permissions.json", [.cursor], .keys(["autoRun"])),
    .init(.permissions, ".cursor/sandbox.json", [.cursor]),
    .init(.permissions, ".codex/config.toml", [.codex], .keys(codexPermissions)),
    .init(.permissions, "opencode.json", [.opencode], .keys(["permissions", "permission"])),
    .init(.permissions, "opencode.jsonc", [.opencode], .keys(["permissions", "permission"])),
    .init(
      .permissions, ".opencode/opencode.json", [.opencode], .keys(["permissions", "permission"])),
    .init(
      .permissions, ".config/opencode/opencode.json", [.opencode],
      .keys(["permissions", "permission"])),
    .init(
      .permissions, ".config/opencode/opencode.jsonc", [.opencode],
      .keys(["permissions", "permission"])),
    .init(
      .permissions, ".gemini/antigravity-cli/settings.json", [.antigravityCLI],
      .keys(["permissions"])),
  ]
}

public struct ContextItem: Codable, Hashable, Identifiable, Sendable {
  public let kind: ContextKind
  public let name: String
  public let path: String
  /// The part of a shared settings file this item describes.
  public let section: String?
  public let detail: String
  public let readers: [Harness]
  public let bytes: Int?
  public let linked: Bool
  public let note: String?
  public var id: String { [kind.rawValue, path, section ?? "", name].joined(separator: "\u{1F}") }
  public var isFolder: Bool { kind.skillFolder != nil }
}
public struct ContextIssue: Codable, Hashable, Sendable {
  public let path: String
  public let message: String
}
public struct ContextInventory: Codable, Sendable {
  public var items: [ContextItem]
  public var issues: [ContextIssue]
}

public func discoverContext(
  home: URL, installations: [Installation]? = nil, reusingFoldersFrom prior: ContextInventory? = nil
) throws
  -> ContextInventory
{
  let scan = ContextScan(home: try Directory(home: home))
  return try scan.run(installations, prior: prior)
}

/// The text behind an item: a file, one section of a settings file, or a
/// folder listing. Links are never followed.
public func contextPreview(home: URL, item: ContextItem) throws -> String {
  guard !item.linked else { throw HubError("This is a link. Harnexit doesn't open link targets.") }
  let scan = ContextScan(home: try Directory(home: home))
  if item.isFolder {
    guard let folder = try scan.directory(item.path) else { throw HubError("The folder is gone.") }
    return scan.listing(folder).joined(separator: "\n")
  }
  if let section = item.section {
    guard let text = try scan.config(item.path)?.text(of: section) else {
      throw HubError("\(item.path) no longer has this section.")
    }
    return text
  }
  let limit = 262_144
  guard let file = try scan.read(item.path, limit: limit) else {
    throw HubError("The file is gone.")
  }
  guard let text = decodeText(file.data), !text.contains("\0") else {
    throw HubError("This file isn't UTF-8 text.")
  }
  return file.size > limit ? text + "\n… The first 256 KB are shown." : text
}

/// UTF-8 text that may have been cut inside a character.
private func decodeText(_ data: Data) -> String? {
  for drop in 0...3 where data.count >= drop {
    if let text = String(data: data.dropLast(drop), encoding: .utf8) { return text }
  }
  return nil
}

final class ContextScan {
  let home: Directory
  private var items = [ContextItem]()
  private var issues = [ContextIssue]()
  private var budget = 20_000
  private var configs = [String: SettingsFile]()

  init(home: Directory) { self.home = home }

  func run(_ installations: [Installation]?, prior: ContextInventory?) throws -> ContextInventory {
    for source in ContextSource.all {
      do { try collect(source) } catch { report(source.path, error) }
    }
    nestedInstructions()
    if let prior, prior.issues.isEmpty {
      items.append(contentsOf: prior.items.filter { $0.isFolder })
    } else {
      skillFolders(installations)
    }
    resolveReaders()
    return .init(items: items, issues: issues)
  }

  private func report(_ path: String, _ error: Error) {
    let issue = ContextIssue(path: path, message: error.localizedDescription)
    if issues.count < 64, !issues.contains(issue) { issues.append(issue) }
  }

  // MARK: File access

  private func type(_ dir: Directory, _ name: String) throws -> UInt32? {
    try dir.info(name).map { UInt32($0.st_mode) & 0o170000 }
  }
  private func names(_ dir: Directory, _ path: String) throws -> [String] {
    let listing = try dir.listing(limit: min(budget, 2048), partial: true)
    budget -= listing.inspected
    if listing.truncated { report(path, HubError("Too many entries. Some aren't listed.")) }
    return listing.names
  }
  /// Nil when any folder on the path is absent.
  func directory(_ path: String) throws -> Directory? {
    var dir = home
    for part in path.split(separator: "/").map(String.init) {
      guard let kind = try type(dir, part) else { return nil }
      guard kind != 0o120000 else {
        throw HubError("\(part) is a linked folder. Harnexit doesn't open link targets.")
      }
      guard kind == 0o040000 else { throw HubError("\(part) isn't a folder.") }
      dir = try dir.child(part)
    }
    return dir
  }
  private func split(_ path: String) -> (folder: String, name: String) {
    var parts = path.split(separator: "/").map(String.init)
    let name = parts.removeLast()
    return (parts.joined(separator: "/"), name)
  }
  func read(_ path: String, limit: Int) throws -> (data: Data, size: Int)? {
    let (folder, name) = split(path)
    guard let dir = try directory(folder), try dir.info(name) != nil else { return nil }
    return try dir.head(name, limit: limit)
  }
  func config(_ path: String) throws -> SettingsFile? {
    if let known = configs[path] { return known }
    let limit = 4_194_304
    let (folder, name) = split(path)
    guard let dir = try directory(folder), let kind = try type(dir, name) else { return nil }
    guard kind != 0o120000 else {
      throw HubError("Linked file. Harnexit doesn't open link targets.")
    }
    let file = try dir.head(name, limit: limit)
    guard file.size <= limit, let text = String(data: file.data, encoding: .utf8) else {
      throw HubError("The settings file is too large or isn't UTF-8.")
    }
    let parsed = try SettingsFile(text, toml: path.hasSuffix(".toml"))
    configs[path] = parsed
    return parsed
  }
  /// Relative file paths below a folder, up to 500.
  func listing(_ folder: Directory) -> [String] {
    var result = [String]()
    func walk(_ dir: Directory, _ prefix: String, _ depth: Int) {
      guard depth < 8, let names = try? dir.listing(limit: 1024, partial: true).names else {
        return
      }
      for name in names where result.count < 500 && name != ".DS_Store" {
        switch try? type(dir, name) {
        case 0o040000:
          if let child = try? dir.child(name) { walk(child, prefix + name + "/", depth + 1) }
        case 0o120000: result.append(prefix + name + " (link)")
        default: result.append(prefix + name)
        }
      }
    }
    walk(folder, "", 0)
    return result
  }

  // MARK: Collection

  private func add(
    _ source: ContextSource, name: String, path: String, section: String? = nil,
    detail: String = "", bytes: Int? = nil, linked: Bool = false
  ) {
    items.append(
      .init(
        kind: source.kind, name: name, path: path, section: section, detail: detail,
        readers: source.readers, bytes: bytes, linked: linked, note: source.note))
  }

  private func addFile(
    _ source: ContextSource, _ dir: Directory, _ file: String, path: String, name: String
  ) {
    do {
      guard let kind = try type(dir, file) else { return }
      if kind == 0o120000 {
        add(source, name: name, path: path, detail: "Linked file", linked: true)
      } else if kind == 0o100000 {
        let head = try dir.head(file, limit: 16_384)
        let text = decodeText(head.data) ?? ""
        add(
          source, name: name, path: path,
          detail: file.hasSuffix(".json") ? "" : describe(text, toml: file.hasSuffix(".toml")),
          bytes: head.size)
      }
    } catch { report(path, error) }
  }

  private func collect(_ source: ContextSource) throws {
    switch source.form {
    case .file:
      let (folder, name) = split(source.path)
      guard let dir = try directory(folder) else { return }
      addFile(source, dir, name, path: source.path, name: name)
    case .files(let types, let depth):
      // A single * stands for every folder at that level.
      if let star = source.path.range(of: "/*/") {
        let base = String(source.path[..<star.lowerBound])
        let rest = String(source.path[star.upperBound...])
        guard let dir = try directory(base) else { return }
        for name in try names(dir, base) where try type(dir, name) == 0o040000 {
          let path = base + "/" + name + "/" + rest
          if let child = try directory(path) { files(source, child, path, "", types, depth) }
        }
      } else if let dir = try directory(source.path) {
        files(source, dir, source.path, "", types, depth)
      }
    case .folders(let manifests):
      guard let dir = try directory(source.path) else { return }
      for name in try names(dir, source.path) where !name.hasPrefix(".") {
        let path = source.path + "/" + name
        do {
          guard try type(dir, name) == 0o040000 else { continue }
          for manifest in manifests {
            guard let data = try read(path + "/" + manifest, limit: 262_144)?.data else { continue }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let parts = [
              (json?["version"] as? String).map { "Version " + $0 },
              json?["description"] as? String,
            ]
            add(
              source, name: json?["name"] as? String ?? name, path: path + "/" + manifest,
              detail: parts.compactMap { $0 }.joined(separator: " · "))
            break
          }
        } catch { report(path, error) }
      }
    case .keys(let keys):
      guard let file = try config(source.path) else { return }
      if source.kind == .permissions {
        let found = keys.filter { file.has($0) }
        guard !found.isEmpty else { return }
        add(
          source, name: split(source.path).name, path: source.path,
          section: found.joined(separator: ","),
          detail: found.map { file.summary(of: $0) }.joined(separator: " · "))
      } else if let key = keys.first(where: file.has) {
        for entry in file.entries(of: key, kind: source.kind) {
          add(source, name: entry.name, path: source.path, section: key, detail: entry.detail)
        }
      }
    case .entries:
      guard let file = try config(source.path) else { return }
      for entry in file.entries(of: nil, kind: source.kind) {
        add(
          source, name: entry.name, path: source.path, section: entry.name, detail: entry.detail)
      }
    }
  }

  private func files(
    _ source: ContextSource, _ dir: Directory, _ path: String, _ prefix: String,
    _ types: [String], _ depth: Int
  ) {
    do {
      for name in try names(dir, path) where !name.hasPrefix(".") {
        let next = path + "/" + name
        let kind = try type(dir, name)
        if kind == 0o040000 {
          if depth > 0 {
            files(source, try dir.child(name), next, prefix + name + "/", types, depth - 1)
          }
        } else if let type = types.first(where: { name.hasSuffix("." + $0) }) {
          addFile(
            source, dir, name, path: next, name: prefix + String(name.dropLast(type.count + 1)))
        } else if kind == 0o120000, depth > 0 {
          report(next, HubError("Linked folder. Harnexit doesn't open link targets."))
        }
      }
    } catch { report(path, error) }
  }

  /// Instruction files below the top of a project, up to six folders deep.
  /// A home folder is never searched: that would reach every project in it.
  private func nestedInstructions() {
    guard !home.isUserHome else { return }
    let roots = Dictionary(
      ContextSource.all.filter { $0.kind == .instructions }.map { ($0.path, $0.readers) },
      uniquingKeysWith: { first, _ in first })
    var folders = 0
    var entries = 0
    var incomplete = false
    func walk(_ dir: Directory, _ prefix: String, _ depth: Int) {
      guard folders < 2_000, entries < 50_000 else {
        incomplete = true
        return
      }
      folders += 1
      let listing: (folders: [String], others: [String], inspected: Int, truncated: Bool)
      do { listing = try dir.kinds(limit: min(4096, 50_000 - entries)) } catch {
        report(prefix, error)
        return
      }
      entries += listing.inspected
      incomplete = incomplete || listing.truncated
      if !prefix.isEmpty {
        let folder = String(prefix.dropLast())
        for name in listing.others where ContextSource.nestedNames.contains(name) {
          let note =
            name == "AGENTS.override.md"
            ? "Replaces AGENTS.md in \(folder) for Codex."
            : "Read when an agent works in \(folder)."
          addFile(
            .init(.instructions, prefix + name, roots[name] ?? [], note: note), dir, name,
            path: prefix + name, name: name)
        }
      }
      guard depth < 6 else { return }
      for name in listing.folders
      where !name.hasPrefix(".") && !ContextSource.skippedFolders.contains(name) {
        guard folders < 2000, entries < 50_000 else {
          incomplete = true
          break
        }
        do { walk(try dir.child(name), prefix + name + "/", depth + 1) } catch {
          report(prefix + name, error)
        }
      }
    }
    walk(home, "", 0)
    if incomplete {
      report(
        "**/AGENTS.md",
        HubError("Large project. Instruction files in some subfolders aren't listed."))
    }
  }

  private func skillFolders(_ installations: [Installation]?) {
    var seen = Set<String>()
    var skills = [(path: String, name: String, readers: [Harness])]()
    let rows = installations ?? (try? discover(home: home)) ?? []
    for row in rows {
      for skill in row.skills where !skill.linked && seen.insert(skill.id).inserted {
        skills.append(
          (skill.id, skill.name, rows.filter { $0.roots.contains(skill.root) }.map(\.harness)))
      }
    }
    for skill in skills {
      for kind in ContextKind.allCases {
        guard let folder = kind.skillFolder else { continue }
        let path = skill.path + "/" + folder
        do {
          guard let dir = try directory(path) else { continue }
          let files = listing(dir)
          let shown = files.prefix(4).joined(separator: ", ") + (files.count > 4 ? ", …" : "")
          let count =
            files.count >= 500 ? "500+ files" : "\(files.count) file\(files.count == 1 ? "" : "s")"
          add(
            .init(kind, path, skill.readers), name: skill.name, path: path,
            detail: files.isEmpty ? "Empty" : count + ": " + shown)
        } catch { report(path, error) }
      }
    }
  }

  /// Some tools read another tool's file only when their own is missing.
  private func resolveReaders() {
    let paths = Set(items.filter { $0.kind == .instructions }.map(\.path))
    let ownsClaude = ["CLAUDE.md", ".claude/CLAUDE.md", "CLAUDE.local.md"].contains(
      where: paths.contains)
    let userScope = ((try? directory(".config/opencode")) ?? nil) != nil
    items = items.map { item in
      guard item.kind == .instructions else { return item }
      var readers = item.readers
      switch item.path {
      case "AGENTS.md":
        if paths.contains("AGENTS.override.md") { readers.removeAll { $0 == .codex } }
        if !ownsClaude { readers.insert(.claude, at: 0) }
      case ".codex/AGENTS.md":
        if paths.contains(".codex/AGENTS.override.md") { readers = [] }
      case "CLAUDE.md": if !paths.contains("AGENTS.md") { readers.append(.opencode) }
      case ".claude/CLAUDE.md":
        if userScope, !paths.contains(".config/opencode/AGENTS.md") { readers.append(.opencode) }
      default:
        if item.path.hasSuffix("/AGENTS.md"),
          paths.contains(String(item.path.dropLast("AGENTS.md".count)) + "AGENTS.override.md")
        {
          readers.removeAll { $0 == .codex }
        }
      }
      return .init(
        kind: item.kind, name: item.name, path: item.path, section: item.section,
        detail: item.detail, readers: readers, bytes: item.bytes, linked: item.linked,
        note: item.note)
    }
  }

  /// The description from a file's header, or its first line of text.
  private func describe(_ text: String, toml: Bool) -> String {
    let fields = toml ? tomlFields(text) : frontmatter(text).fields
    if let value = fields["description"], !value.isEmpty { return String(value.prefix(300)) }
    let body = toml ? "" : frontmatter(text).body
    let line = body.split(separator: "\n").lazy
      .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#> \t\r")) }
      .first { !$0.isEmpty && !$0.hasPrefix("<!--") }
    return String((line ?? "").prefix(300))
  }
}

/// Top-level `key: value` pairs of YAML frontmatter, enough to label a file.
func frontmatter(_ text: String) -> (fields: [String: String], body: Substring) {
  let lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
  func trimmed(_ line: Substring) -> String { line.trimmingCharacters(in: .whitespaces) }
  guard let first = lines.first, trimmed(first).trimmingCharacters(in: .newlines) == "---",
    let end = lines.dropFirst().firstIndex(where: {
      trimmed($0).trimmingCharacters(in: .newlines) == "---"
    })
  else { return ([:], text[...]) }
  var fields = [String: String]()
  var current: String?
  for line in lines[1..<end] {
    if line.first == " " || line.first == "\t" {
      // Continuation of a folded or literal block.
      if let current, let known = fields[current] {
        fields[current] = (known + " " + trimmed(line)).trimmingCharacters(
          in: .whitespacesAndNewlines)
      }
    } else if let colon = line.firstIndex(of: ":") {
      let key = trimmed(line[..<colon])
      let value = trimmed(line[line.index(after: colon)...])
        .trimmingCharacters(in: CharacterSet(charactersIn: "\r\"'"))
      fields[key] = [">", "|", ">-", "|-"].contains(value) ? "" : value
      current = key
    }
  }
  return (fields, lines[(end + 1)...].joined(separator: "\n")[...])
}

/// `key = "value"` pairs before the first table of a TOML file.
func tomlFields(_ text: String) -> [String: String] {
  var fields = [String: String]()
  for line in SettingsFile.tables(text).first?.lines ?? [] {
    guard let equals = line.firstIndex(of: "=") else { continue }
    let key = line[..<equals].trimmingCharacters(in: .whitespaces)
    fields[key] = line[line.index(after: equals)...]
      .trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\"'"))
  }
  return fields
}

/// Reads named sections of JSON, JSONC and TOML settings. It reports names and
/// counts; only `text(of:)`, used for the preview, returns values.
struct SettingsFile {
  struct Table {
    let path: [String]
    var lines: [String]
  }
  private var json: [String: Any] = [:]
  private var toml: [Table] = []

  init(_ text: String, toml isTOML: Bool) throws {
    if isTOML {
      toml = Self.tables(text)
    } else {
      let clean = Data(Self.withoutComments(text).utf8)
      guard let object = (try? JSONSerialization.jsonObject(with: clean)) as? [String: Any] else {
        throw HubError("The file isn't valid JSON.")
      }
      json = object
    }
  }

  /// Splits TOML into tables. The first table holds the root keys.
  static func tables(_ text: String) -> [Table] {
    var result = [Table(path: [], lines: [])]
    var quote: String?
    for raw in text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }) {
      let line = String(raw)
      let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
      if quote == nil, trimmed.hasPrefix("["), let close = trimmed.lastIndex(of: "]") {
        let name = trimmed[..<close].trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        result.append(Table(path: dotted(name), lines: [line]))
        continue
      }
      result[result.count - 1].lines.append(line)
      for mark in ["\"\"\"", "'''"] where quote == nil || quote == mark {
        let count = line.components(separatedBy: mark).count - 1
        if count % 2 == 1 { quote = quote == nil ? mark : nil }
      }
    }
    return result
  }
  private static func dotted(_ name: String) -> [String] {
    var parts = [""]
    var quote: Character?
    for character in name {
      if let open = quote {
        if character == open { quote = nil } else { parts[parts.count - 1].append(character) }
      } else if character == "\"" || character == "'" {
        quote = character
      } else if character == "." {
        parts.append("")
      } else {
        parts[parts.count - 1].append(character)
      }
    }
    return parts.map { $0.trimmingCharacters(in: .whitespaces) }
  }
  /// Removes // and /* */ comments and trailing commas outside strings.
  static func withoutComments(_ text: String) -> String {
    var output = [Character]()
    let source = Array(text)
    var index = 0
    var inString = false
    while index < source.count {
      let character = source[index]
      let next = index + 1 < source.count ? source[index + 1] : " "
      if inString {
        output.append(character)
        if character == "\\" {
          output.append(next)
          index += 1
        } else if character == "\"" {
          inString = false
        }
      } else if character == "\"" {
        inString = true
        output.append(character)
      } else if character == "/" && next == "/" {
        while index < source.count && !source[index].isNewline { index += 1 }
        continue
      } else if character == "/" && next == "*" {
        index += 2
        while index + 1 < source.count && !(source[index] == "*" && source[index + 1] == "/") {
          index += 1
        }
        index += 1
      } else {
        if character == "]" || character == "}" {
          var last = output.count - 1
          while last >= 0 && output[last].isWhitespace { last -= 1 }
          if last >= 0 && output[last] == "," { output.remove(at: last) }
        }
        output.append(character)
      }
      index += 1
    }
    return String(output)
  }

  private func rootValue(_ key: String) -> String? {
    guard let line = toml.first?.lines.first(where: { tomlKey($0) == key }),
      let equals = line.firstIndex(of: "=")
    else { return nil }
    return line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
  }
  private func tomlKey(_ line: String) -> String? {
    line.firstIndex(of: "=").map { line[..<$0].trimmingCharacters(in: .whitespaces) }
  }

  func has(_ key: String) -> Bool {
    if let value = json[key] {
      if let list = value as? [Any] { return !list.isEmpty }
      if let object = value as? [String: Any] { return !object.isEmpty }
      return !(value is NSNull)
    }
    return toml.dropFirst().contains { $0.path.first == key } || rootValue(key) != nil
  }

  func text(of section: String) -> String? {
    // Permissions can span several root keys, joined by commas.
    let keys = json[section] != nil ? [section] : section.split(separator: ",").map(String.init)
    if !toml.isEmpty {
      let root = (toml.first?.lines ?? []).filter { line in tomlKey(line).map(keys.contains) == true
      }
      let tables = toml.dropFirst().filter { $0.path.first.map(keys.contains) == true }
        .flatMap(\.lines)
      let lines = root + (root.isEmpty || tables.isEmpty ? [] : [""]) + tables
      return lines.isEmpty
        ? nil : lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }
    let picked = json.filter { keys.contains($0.key) }
    guard !picked.isEmpty,
      let data = try? JSONSerialization.data(
        withJSONObject: picked, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    else { return nil }
    return String(decoding: data, as: UTF8.self)
  }

  /// Counts for a permissions section, such as "allow 12 · deny 3".
  func summary(of key: String) -> String {
    if let value = json[key] {
      if let rules = value as? [Any] { return "\(rules.count) rule\(rules.count == 1 ? "" : "s")" }
      guard let object = value as? [String: Any] else { return key }
      return object.keys.sorted().map { name in
        if let list = object[name] as? [Any] { return "\(name) \(list.count)" }
        if let text = object[name] as? String,
          ["defaultMode", "allow", "ask", "deny"].contains(text) || name == "defaultMode"
        {
          return "\(name): \(text)"
        }
        return name
      }.joined(separator: " · ")
    }
    if let value = rootValue(key) {
      return key + ": "
        + (value.hasPrefix("{")
          ? "custom" : value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")))
    }
    let names = Set(toml.filter { $0.path.first == key }.compactMap { $0.path.dropFirst().first })
    return names.isEmpty ? key : key + ": " + names.sorted().joined(separator: ", ")
  }

  func entries(of key: String?, kind: ContextKind) -> [(name: String, detail: String)] {
    if !toml.isEmpty {
      let tables = toml.filter { $0.path.first == key && $0.path.count > 1 }
      let names = Set(tables.map { $0.path[1] }).sorted()
      return names.map { name in
        let own = tables.filter { $0.path[1] == name }
        switch kind {
        case .plugins:
          let off = own.flatMap(\.lines).contains {
            tomlKey($0) == "enabled" && $0.contains("false")
          }
          return (name, off ? "Off" : "On")
        case .hooks:
          let handlers = own.filter { $0.path.count > 2 && $0.path[2] == "hooks" }.count
          return (name, Self.handlers(max(handlers, 1)))
        default: return (name, "")
        }
      }
    }
    let value: Any? = key.map { json[$0] as Any } ?? json
    if let list = value as? [Any] {
      return list.map { entry in
        ((entry as? String) ?? (entry as? [String: Any])?["package"] as? String ?? "Entry", "")
      }
    }
    guard let object = value as? [String: Any] else {
      return []
    }
    return object.keys.sorted().filter { !$0.hasPrefix("$") }.map { name in
      (name, Self.detail(object[name], kind))
    }
  }
  private static func handlers(_ count: Int) -> String {
    "\(count) handler\(count == 1 ? "" : "s")"
  }
  private static func detail(_ value: Any?, _ kind: ContextKind) -> String {
    switch kind {
    case .plugins: return (value as? Bool).map { $0 ? "On" : "Off" } ?? ""
    case .hooks:
      if let groups = value as? [[String: Any]] {
        let count = groups.reduce(0) { $0 + (($1["hooks"] as? [Any])?.count ?? 1) }
        let matchers = groups.compactMap { $0["matcher"] as? String }.filter { !$0.isEmpty }
        return handlers(count) + (matchers.isEmpty ? "" : " · " + matchers.joined(separator: ", "))
      }
      // Antigravity names each hook and lists its events inside.
      let events = (value as? [String: Any] ?? [:]).filter { $0.value is [Any] }.keys.sorted()
      let off = (value as? [String: Any])?["enabled"] as? Bool == false
      return ((off ? ["Off"] : []) + events).joined(separator: " · ")
    default: return ""
    }
  }
}

/// The text of the first of these keys in a JSON, JSONC or TOML settings
/// file, so two versions can be compared. Nil when the file has none of them
/// or can't be read.
package func settingsSection(_ text: String, toml: Bool, keys: [String]) -> String? {
  guard let file = try? SettingsFile(text, toml: toml) else { return nil }
  return file.text(of: keys.joined(separator: ","))
}

/// JSONC without its comments and trailing commas.
package func withoutJSONComments(_ text: String) -> String { SettingsFile.withoutComments(text) }
