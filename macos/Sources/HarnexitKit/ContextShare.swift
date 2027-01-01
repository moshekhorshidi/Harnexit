import CryptoKit
import Darwin
import Foundation
import SkillInventory
import Yams

/// Copies instructions, subagents, commands and rules from one tool's format
/// into another's, after a review. Formats are converted field by field and
/// every field that can't carry over is named in the review.
public enum ContextShare {
  public struct Target: Identifiable, Hashable, Sendable {
    public let path: String
    public let readers: [Harness]
    public var id: String { path }
    public var title: String {
      readers.map(\.rawValue).joined(separator: ", ") + " · " + path
    }
  }

  public struct Plan: Identifiable, Sendable {
    public let id = UUID()
    public let source: String
    public let item: ContextItem
    public let target: Target
    public let text: String
    /// The destination as it was when the plan was made, or nil for a new file.
    public let before: String?
    public let notes: [String]
    public var change: String? {
      textPreview(before: before.map { Data($0.utf8) }, after: Data(text.utf8))
    }
    public var unchanged: Bool { before?.utf8.elementsEqual(text.utf8) == true }
  }

  public static func sharable(_ kind: ContextKind) -> Bool {
    [.instructions, .subagents, .commands, .rules].contains(kind)
  }

  /// A home folder holds user-wide context; any other folder is a project.
  public static func userScope(_ home: URL) -> Bool {
    let user = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
    return home.standardizedFileURL.path == user
  }

  /// Where an item can go, other than where it already is.
  public static func targets(for item: ContextItem, userScope: Bool) -> [Target] {
    guard sharable(item.kind), !item.linked, item.section == nil,
      item.path.hasSuffix(".md") || item.path.hasSuffix(".mdc")
        || (item.kind == .subagents && item.path.hasSuffix(".toml"))
    else { return [] }
    let name = item.name.split(separator: "/").last.map(String.init) ?? item.name
    return destinations(kind: item.kind, name: name, userScope: userScope).filter {
      $0.path != item.path
    }
  }

  public static func destinations(kind: ContextKind, name: String, userScope: Bool) -> [Target] {
    guard (try? component(name)) != nil else { return [] }
    let google: [Harness] = [.antigravity, .antigravityCLI]
    var list: [Target]
    switch kind {
    case .instructions:
      list =
        userScope
        ? [
          Target(path: ".claude/CLAUDE.md", readers: [.claude]),
          Target(path: ".codex/AGENTS.md", readers: [.codex]),
          Target(path: ".config/opencode/AGENTS.md", readers: [.opencode]),
          Target(path: ".gemini/GEMINI.md", readers: google),
        ]
        : [
          Target(path: "AGENTS.md", readers: [.codex, .cursor, .opencode, .pi, .copilot] + google),
          Target(path: "CLAUDE.md", readers: [.claude]),
          Target(path: "GEMINI.md", readers: google),
        ]
    case .subagents:
      list = [
        Target(path: ".claude/agents/\(name).md", readers: [.claude, .cursor]),
        Target(path: ".cursor/agents/\(name).md", readers: [.cursor]),
        Target(path: ".codex/agents/\(name).toml", readers: [.codex]),
        Target(
          path: (userScope ? ".config/opencode" : ".opencode") + "/agents/\(name).md",
          readers: [.opencode]),
        Target(
          path: (userScope ? ".gemini/config" : ".agents") + "/agents/\(name).md", readers: google),
      ]
    case .commands:
      list = [
        Target(path: ".claude/commands/\(name).md", readers: [.claude]),
        Target(path: ".cursor/commands/\(name).md", readers: [.cursor]),
        Target(
          path: (userScope ? ".config/opencode" : ".opencode") + "/commands/\(name).md",
          readers: [.opencode]),
      ]
    case .rules:
      list =
        [Target(path: ".claude/rules/\(name).md", readers: [.claude])]
        + (userScope ? [] : [Target(path: ".cursor/rules/\(name).mdc", readers: [.cursor])])
        + [
          Target(
            path: (userScope ? ".gemini/config" : ".agents") + "/rules/\(name).md", readers: google)
        ]
    default: list = []
    }
    return list
  }

  public static func plan(home: URL, item: ContextItem, target: Target) throws -> Plan {
    guard !item.linked, item.section == nil, let source = try read(home: home, path: item.path)
    else { throw HubError("The original file is unavailable.") }
    let (text, notes) = try convert(source, kind: item.kind, from: item.path, to: target)
    let root = try Directory(home: home)
    let before = try current(root, target.path)
    return Plan(
      source: source, item: item, target: target, text: text, before: before, notes: notes)
  }

  /// Writes the reviewed text. A replaced file is kept in the vault first, and
  /// the write stops if anyone changed the destination since the review.
  /// Returns where the previous version was kept.
  @discardableResult
  public static func apply(home: URL, plan: Plan) throws -> String? {
    try write(home: home, path: plan.target.path, before: plan.before, text: plan.text)
  }

  /// The file's current text, or nil if it doesn't exist.
  public static func read(home: URL, path: String) throws -> String? {
    try current(try Directory(home: home), try checked(path))
  }

  /// Files the editor opens: text formats agents read.
  public static func editable(_ path: String) -> Bool {
    let name = String(path.split(separator: "/").last ?? "")
    let types = [
      "md", "mdc", "json", "jsonc", "toml", "rules", "txt", "yaml", "yml", "sh", "py", "js", "ts",
    ]
    return name == ".cursorrules" || types.contains(where: { name.hasSuffix("." + $0) })
  }

  /// Locate existing file backups without creating a vault or following directory links.
  public static func backupFolder(home: URL) throws -> URL? {
    let root = try Directory(home: home)
    let name = try Library.vaultName(in: root)
    guard try root.info(name) != nil else { return nil }
    let vault = try root.child(name)
    guard try vault.info("replaced") != nil else { return nil }
    _ = try vault.child("replaced")
    return home.appendingPathComponent(name, isDirectory: true)
      .appendingPathComponent("replaced", isDirectory: true)
  }

  /// Saves an edited file after checking its format. The write stops if the
  /// file changed since `before` was read, and a replaced file is kept in the
  /// vault. Returns where the previous version was kept.
  @discardableResult
  public static func save(home: URL, path: String, before: String?, text: String) throws
    -> String?
  {
    guard !text.utf8.contains(0) else { throw HubError("The editor only saves plain text.") }
    try validate(path: path, text: text)
    return try write(home: home, path: path, before: before, text: text)
  }

  static func checked(_ path: String) throws -> String {
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    guard !path.hasPrefix("/"), !parts.isEmpty,
      !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
    else { throw HubError("\(path) isn't a path inside this folder.") }
    return path
  }

  static func write(home: URL, path: String, before: String?, text: String) throws
    -> String?
  {
    let path = try checked(path)
    let root = try Directory(home: home)
    guard text.utf8.count <= 4_194_304 else {
      throw HubError("This file exceeds the editor limit of 4 MiB.")
    }
    guard try current(root, path).map({ Data($0.utf8) }) == before.map({ Data($0.utf8) }) else {
      throw HubError("\(path) changed after the review. Review it again.")
    }
    var parts = path.split(separator: "/").map(String.init)
    let name = parts.removeLast()
    var parent = root
    for part in parts { parent = try parent.child(part, create: true) }
    var kept: String?
    if let before = before {
      let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(
        of: ":", with: "")
      let vault = try Library.vault(in: root, create: true)
      let folder = try vault.child("replaced", create: true)
      // A path can exceed NAME_MAX and multiple edits can occur in the same second.
      let prefix = stamp + "-" + UUID().uuidString + "-"
      let copy = prefix + (name.utf8.count <= 255 - prefix.utf8.count ? name : "original")
      try folder.writeNew(copy, Data(before.utf8))
      try folder.flush()
      kept =
        (try Library.vaultName(in: root)) + "/replaced/" + copy
    }
    // Keep the mode of a replaced file. New files get the usual 644, so the
    // copy is readable like any other file in a repository.
    let mode = try parent.info(name).map { mode_t($0.st_mode) & 0o777 } ?? 0o644
    let stage = ".hub-" + UUID().uuidString
    try parent.writeNew(stage, Data(text.utf8), mode: mode)
    var cleanStage = true
    defer { if cleanStage { unlinkat(parent.fd, stage, 0) } }
    try check(fchmodat(parent.fd, stage, mode, AT_SYMLINK_NOFOLLOW) == 0, "Set file mode")

    if before == nil {
      guard renameatx_np(parent.fd, stage, parent.fd, name, UInt32(RENAME_EXCL)) == 0 else {
        if errno == EEXIST { throw HubError("\(path) appeared after the review.") }
        try check(false, "Create \(path)")
        return nil
      }
    } else {
      try check(
        renameatx_np(parent.fd, stage, parent.fd, name, UInt32(RENAME_SWAP)) == 0,
        "Replace \(path)")
      // The swapped-out file must be the one the user reviewed.
      let swapped = try? parent.readFile(stage, limit: 4_194_304).0
      if swapped != before.map({ Data($0.utf8) }) {
        guard renameatx_np(parent.fd, stage, parent.fd, name, UInt32(RENAME_SWAP)) == 0 else {
          cleanStage = false
          throw HubError(
            "Could not roll back the save of \(path). Check \(stage) beside it before retrying.")
        }
        throw HubError("\(path) changed during the update. Nothing was replaced.")
      }
    }
    try parent.flush()
    return kept
  }

  private static func current(_ root: Directory, _ path: String) throws -> String? {
    guard let data = try fileData(root, path, limit: 4_194_304) else { return nil }
    guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
      throw HubError("\(path) isn't UTF-8 text.")
    }
    return text
  }

  static func fileData(_ root: Directory, _ path: String, limit: Int) throws -> Data? {
    var parts = try checked(path).split(separator: "/").map(String.init)
    let name = parts.removeLast()
    var dir = root
    for part in parts {
      guard let info = try dir.info(part) else { return nil }
      guard info.st_mode & S_IFMT == S_IFDIR else {
        throw HubError("\(part) on the way to \(path) isn't a folder.")
      }
      dir = try dir.child(part)
    }
    guard let info = try dir.info(name) else { return nil }
    guard info.st_mode & S_IFMT == S_IFREG else {
      throw HubError("\(path) is a link or special file. Harnexit doesn't replace it.")
    }
    guard info.st_size <= limit else {
      throw HubError("\(path) exceeds the \(limit / 1_048_576) MiB inspection limit.")
    }
    return try dir.readFile(name, limit: limit).0
  }

  // MARK: Conversion

  static func split(_ text: String) throws -> (fields: [String: Any], body: String) {
    let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---",
      let end = lines.dropFirst().firstIndex(where: {
        $0.trimmingCharacters(in: .whitespacesAndNewlines) == "---"
      })
    else { return ([:], text) }
    let yaml = lines[1..<end].map(quotingGlob).joined(separator: "\n")
    try checkHeader(yaml)
    guard let fields = (try? Yams.load(yaml: yaml)) as? [String: Any] ?? (yaml.isEmpty ? [:] : nil)
    else {
      throw HubError(
        "The header of this file isn't valid YAML. Fix it in an editor, then share it again.")
    }
    let body = lines[(end + 1)...].joined(separator: "\n")
    return (fields, body.hasPrefix("\n") ? String(body.dropFirst()) : body)
  }

  /// Cursor writes `globs: *.ts` without quotes, which YAML reads as an alias.
  private static func quotingGlob(_ line: String) -> String {
    guard line.hasPrefix("globs:") else { return line }
    let value = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
    guard value.hasPrefix("*") else { return line }
    return "globs: '" + value.replacingOccurrences(of: "'", with: "''") + "'"
  }

  static func join(_ fields: [(String, Any)], _ body: String) throws -> String {
    guard !fields.isEmpty else { return body }
    var header = ""
    for (key, value) in fields { header += try Yams.dump(object: [key: value]) }
    return "---\n" + header + "---\n" + body
  }

  private static func list(_ value: Any?) -> [String] {
    if let text = value as? String {
      return text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
    }
    return (value as? [Any])?.compactMap { $0 as? String } ?? []
  }

  private static func dropped(_ fields: [String: Any], keeping: Set<String>) -> String? {
    let left = fields.keys.filter { !keeping.contains($0) }.sorted()
    guard !left.isEmpty else { return nil }
    return "Left out because the formats differ: " + left.joined(separator: ", ")
      + ". Set them again in the copy if you need them."
  }

  static func convert(_ source: String, kind: ContextKind, from: String, to target: Target) throws
    -> (String, [String])
  {
    var notes = [String]()
    switch kind {
    case .instructions:
      let imports = source.components(separatedBy: "\n").contains {
        $0.range(of: #"(^|\s)@[~./A-Za-z0-9_-]+\.md\b"#, options: .regularExpression) != nil
      }
      if imports, !target.readers.contains(.claude) {
        notes.append(
          "This file imports other files with @path. Check whether the destination tool supports imports."
        )
      }
      return (source, notes)

    case .subagents:
      if from.hasSuffix(".toml") {
        let info = try Templates.inspect(source, path: from)
        guard !info.body.isEmpty else { throw HubError("Missing developer instructions.") }
        let header = info.fields.filter { $0.key != "developer_instructions" }.map {
          ($0.key, $0.value as Any)
        }
        return try convert(join(header, info.body), kind: kind, from: "agent.md", to: target)
      }
      let (fields, body) = try split(source)
      let name =
        fields["name"] as? String
        ?? String(target.path.split(separator: "/").last!.split(separator: ".")[0])
      guard let description = fields["description"] as? String, !description.isEmpty else {
        throw HubError("A subagent needs a description to be shared. Add one to its header first.")
      }
      let limits = [
        "tools", "disallowedTools", "permissionMode", "readonly", "permissions", "permission",
        "sandbox_mode",
      ]
      .filter { fields[$0] != nil }
      if !limits.isEmpty {
        notes.append(
          "The original limits what this agent may do (" + limits.joined(separator: ", ")
            + "). The copy has no such limit until you set one in its own format.")
      }
      if let note = dropped(fields, keeping: ["name", "description"]) { notes.append(note) }
      if target.path.hasSuffix(".toml") {
        func quoted(_ text: String) -> String {
          "\""
            + text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n") + "\""
        }
        let prompt = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let literal =
          prompt.contains("'''") ? quoted(prompt) : "'''\n" + prompt + "\n'''"
        return (
          "name = " + quoted(name) + "\ndescription = " + quoted(description)
            + "\ndeveloper_instructions = " + literal + "\n", notes
        )
      }
      var header: [(String, Any)] = [("name", name), ("description", description)]
      if target.readers == [.opencode] { header.append(("mode", "subagent")) }
      return (try join(header, body), notes)

    case .commands:
      let (fields, body) = try split(source)
      if let note = dropped(fields, keeping: ["description"]) { notes.append(note) }
      if source.contains("$ARGUMENTS") || source.contains("!`") {
        notes.append(
          "Check the placeholders ($ARGUMENTS) and inline shell commands (!`…`). Not every tool supports them."
        )
      }
      let header = (fields["description"] as? String).map { [("description", $0 as Any)] } ?? []
      return (try join(header, body), notes)

    case .rules:
      let (fields, body) = try split(source)
      // A neutral rule: always on, attached to file patterns, or picked by the agent.
      var globs = list(fields["paths"]) + list(fields["globs"])
      let description = fields["description"] as? String
      var always = globs.isEmpty
      if from.hasSuffix(".mdc") {
        always = fields["alwaysApply"] as? Bool == true
      } else if let trigger = fields["trigger"] as? String {
        always = trigger == "always_on"
        if trigger != "glob" { globs = [] }
      }
      let agentDecides = !always && globs.isEmpty && description != nil
      if let note = dropped(
        fields, keeping: ["paths", "globs", "description", "alwaysApply", "trigger"])
      {
        notes.append(note)
      }
      var header: [(String, Any)] = []
      if target.path.hasSuffix(".mdc") {
        if let description { header.append(("description", description)) }
        if !globs.isEmpty { header.append(("globs", globs.joined(separator: ","))) }
        header.append(("alwaysApply", always))
      } else if target.readers.contains(.claude) {
        if agentDecides {
          notes.append(
            "Claude Code has no rules the agent picks by description. Without file patterns this rule is always loaded."
          )
        } else if !always && globs.isEmpty {
          notes.append("This rule was applied by hand. In Claude Code it is always loaded.")
        }
        if !globs.isEmpty { header.append(("paths", globs)) }
      } else {
        let trigger =
          always
          ? "always_on" : !globs.isEmpty ? "glob" : agentDecides ? "model_decision" : "manual"
        header.append(("trigger", trigger))
        if let description { header.append(("description", description)) }
        if !globs.isEmpty { header.append(("globs", globs.joined(separator: ","))) }
      }
      return (try join(header, body), notes)

    default:
      throw HubError("\(kind.title) can't be shared between tools.")
    }
  }
}
