import Foundation
import SkillInventory

public enum Templates {
  public static let practices: [(String, String)] = [
    (
      "Git approval and publishing",
      "Never create a commit, push to a remote, open a pull request, merge a pull request, publish a release or deploy changes without my explicit approval for that action.\n\nBefore requesting approval, summarize the changes, affected files, verification results, target branch and destination.\n\nApproval for one action does not authorize subsequent actions. After completing an approved action, stop before the next approval-required operation.\n\nNever force-push, rewrite shared history, discard uncommitted work or delete branches without separate explicit approval."
    ),
    (
      "Protect existing work",
      "Inspect the current working tree before editing. Preserve existing changes, including work created by other agents or developers. Keep modifications focused on the requested task. Do not overwrite unrelated files."
    ),
    (
      "Testing and verification",
      "Run relevant tests, formatting checks and builds before declaring work complete. Add regression coverage for bug fixes. Clearly report failed, skipped or unavailable checks."
    ),
    (
      "Secrets and credentials",
      "Never expose credentials, API keys, access tokens or private configuration values in code, logs, documentation or responses. Use the project's established secret-management practices."
    ),
    (
      "Engineering quality",
      "Follow existing architecture and conventions. Prefer simple, maintainable solutions. Avoid unnecessary abstractions, unrelated refactoring and new dependencies without a clear justification."
    ),
    (
      "Honest completion reporting",
      "Clearly distinguish completed work, assumptions, remaining limitations and verification results. Never claim a test passed or an operation succeeded without confirming the result."
    ),
    (
      "Subagent delegation",
      "Give each specialist a clearly defined task, scope and expected output. Avoid overlapping edits. Review delegated results before integrating them. Subagents must respect the same approval requirements as the primary agent."
    ),
    ("Planning", "List dependencies, risks and acceptance checks before a multi-step change."),
    (
      "Debugging",
      "Reproduce the failure, isolate the cause and add a failing test before fixing it."
    ),
    (
      "API compatibility",
      "Check existing clients and document migration steps for breaking changes."
    ),
    (
      "Database migrations",
      "Test upgrades on representative data and verify recovery before rollout."
    ),
    (
      "Accessibility",
      "Check keyboard focus, screen reader labels and contrast at larger text sizes."
    ),
    ("Performance", "Measure a representative workload before and after optimization."),
    ("Documentation", "Update examples and verify the documented commands in a clean workspace."),
    ("Dependency updates", "Review release notes, lockfile changes and transitive dependencies."),
    (
      "Infrastructure changes",
      "Preview resource changes and identify destructive operations before applying them."
    ),
    (
      "Production safety",
      "Confirm the environment, rollback path and monitoring before production changes."
    ),
  ]
  public static let agents: [(String, String)] = [
    ("Code reviewer", "Find bugs and regressions"),
    ("Test engineer", "Identify missing tests and edge cases"),
    ("Security reviewer", "Review defensive controls and sensitive data handling"),
    ("Software architect", "Evaluate architecture and dependencies"),
    ("Documentation writer", "Improve documentation and examples"),
    ("Performance reviewer", "Identify unnecessary work and bottlenecks"),
    ("Accessibility reviewer", "Review keyboard navigation and accessibility"),
    ("Release reviewer", "Check release readiness and compatibility"),
  ]

  public static func append(
    _ selected: [(String, String)], to before: String?, target: ContextShare.Target
  ) throws -> String {
    let old = before ?? ""
    var result = old
    for (title, text) in selected {
      let heading = "## " + title
      guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw HubError("Enter text for " + title)
      }
      if result.localizedCaseInsensitiveContains(heading) || result.contains(text) {
        throw HubError(title + " already appears in this file. Deselect it to continue.")
      }
      result += (result.isEmpty ? "" : "\n\n") + heading + "\n\n" + text + "\n"
    }
    guard result != old else { throw HubError("Select at least one practice.") }
    if old.isEmpty && target.path.hasSuffix(".mdc") {
      return try ContextShare.join([("alwaysApply", true)], result)
    }
    return result
  }

  static func quote(_ value: String) throws -> String {
    String(decoding: try JSONEncoder().encode(value), as: UTF8.self).replacingOccurrences(
      of: "\\/", with: "/")
  }

  public static func specialist(
    name: String, description: String, prompt: String, model: String, limited: Bool,
    target: ContextShare.Target
  ) throws -> String {
    guard !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw HubError("Add a description and instructions.") }
    let native = target.path.hasPrefix(".claude/")
    let body =
      (limited && !native ? "Only inspect files. Do not modify anything or run commands.\n\n" : "")
      + prompt + "\n"
    if target.path.hasSuffix(".toml") {
      var pairs = [("name", name), ("description", description), ("developer_instructions", body)]
      if !model.isEmpty { pairs.append(("model", model)) }
      return try pairs.map { try $0.0 + " = " + quote($0.1) + "\n" }.joined()
    }
    var fields: [(String, Any)] = [("name", name), ("description", description)]
    if !model.isEmpty { fields.append(("model", model)) }
    if native && limited { fields.append(("tools", "Read, Grep, Glob")) }
    return try ContextShare.join(fields, body)
  }

  public struct Summary {
    public let fields: [String: String]
    public let body: String
    public var access: String {
      let keys = [
        "tools", "disallowedTools", "permissionMode", "permissions", "permission", "readonly",
        "sandbox_mode",
      ]
      let settings = keys.compactMap { key in fields[key].map { key + " = " + $0 } }
      return settings.isEmpty ? "Harness defaults" : settings.joined(separator: "\n")
    }
  }

  public static func inspect(_ text: String, path: String) throws -> Summary {
    try ContextShare.validate(path: path, text: text)
    if path.hasSuffix(".toml") {
      var fields = [String: String]()
      var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        .makeIterator()
      while let line = lines.next() {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
        let pair = line.split(separator: "=", maxSplits: 1).map {
          $0.trimmingCharacters(in: .whitespaces)
        }
        if pair.count == 2, pair[0] == "developer_instructions", pair[1] == "'''",
          fields[pair[0]] == nil
        {
          var body = [String]()
          while let part = lines.next() {
            if part == "'''" {
              fields[pair[0]] = body.joined(separator: "\n")
              break
            }
            guard !part.contains("'''") else {
              throw HubError("Review complex TOML in the raw editor.")
            }
            body.append(part)
          }
          guard fields[pair[0]] != nil else { throw HubError("Unclosed instructions.") }
          continue
        }
        guard pair.count == 2, fields[pair[0]] == nil,
          let value = try? JSONDecoder().decode(String.self, from: Data(pair[1].utf8))
        else { throw HubError("Advanced or invalid TOML. Review the raw configuration.") }
        fields[pair[0]] = value
      }
      return Summary(fields: fields, body: fields["developer_instructions"] ?? "")
    }
    let (fields, body) = try ContextShare.split(text)
    guard !fields.isEmpty else { throw HubError("Missing or incomplete YAML header.") }
    return Summary(fields: fields.mapValues { String(describing: $0) }, body: body)
  }

  /// Replace only the prompt. Never serialize unrelated fields or comments.
  public static func replacingPrompt(in text: String, path: String, with prompt: String) throws
    -> String
  {
    try keepingLineEndings(of: text) { try replaced(in: $0, path: path, with: prompt) }
  }

  /// Runs an edit on LF text, then puts back CRLF if every line of the file uses it.
  /// Files with mixed endings go to the edit unchanged.
  private static func keepingLineEndings(of text: String, _ edit: (String) throws -> String) throws
    -> String
  {
    let plain = text.replacingOccurrences(of: "\r\n", with: "\n")
    let windows = plain.replacingOccurrences(of: "\n", with: "\r\n")
    guard plain.utf8.count != text.utf8.count, windows.utf8.elementsEqual(text.utf8) else {
      return try edit(text)
    }
    return try edit(plain).replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\n", with: "\r\n")
  }

  private static func replaced(in text: String, path: String, with prompt: String) throws -> String
  {
    let info = try inspect(text, path: path)
    guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !info.body.isEmpty else {
      throw HubError("Instructions cannot be empty.")
    }
    if path.hasSuffix(".toml") {
      let old = "developer_instructions = " + (try quote(info.body))
      var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
      guard let index = lines.firstIndex(of: old) else {
        throw HubError("Edit multiline TOML in the raw editor.")
      }
      lines[index] = "developer_instructions = " + (try quote(prompt))
      return lines.joined(separator: "\n")
    }
    guard text.hasSuffix(info.body) else { throw HubError("Use the raw editor for this header.") }
    return String(text.dropLast(info.body.count)) + prompt
  }

  public static func duplicate(_ text: String, path: String, name: String) throws -> String {
    try keepingLineEndings(of: text) { try renamed($0, path: path, name: name) }
  }

  private static func renamed(_ text: String, path: String, name: String) throws -> String {
    let info = try inspect(text, path: path)
    guard let old = info.fields["name"] else { return text }
    let toml = path.hasSuffix(".toml")
    var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    let end = toml ? lines.count : lines.dropFirst().firstIndex(of: "---") ?? 0
    guard let i = lines[..<end].firstIndex(where: { $0.hasPrefix(toml ? "name =" : "name:") }),
      [
        toml ? "name = " + (try quote(old)) : "name: " + old,
        toml ? "name = " + (try quote(old)) : "name: \"" + old + "\"",
      ].contains(lines[i])
    else { throw HubError("Complex name field. Use the raw editor.") }
    lines[i] = (toml ? "name = " : "name: ") + (try quote(name))
    return lines.joined(separator: "\n")
  }
}
