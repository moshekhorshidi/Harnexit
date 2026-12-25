import Foundation
import SkillInventory

/// Settings an administrator installed for every account on this Mac. They
/// take precedence over user and project files, so Workspace Doctor lists
/// them. Harnexit only reads them, and shows key names but never values,
/// because managed settings can hold tokens.
public enum ManagedSettings {
  public struct File: Sendable, Hashable, Identifiable {
    /// The absolute path on this Mac.
    public let path: String
    public let label: String
    public let readers: [Harness]
    /// How the tool applies the file.
    public let note: String
    /// The settings it contains, by name only.
    public let detail: String
    public var id: String { path }
  }

  struct Location {
    let folder: String
    let name: String
    let label: String
    let readers: [Harness]
    let note: String
  }

  static let claudeFolder = "Library/Application Support/ClaudeCode"
  static let profiles = "Library/Managed Preferences"

  /// From the Claude Code settings, managed-settings and memory pages, and the
  /// Codex managed-configuration page, read in December 2026.
  static let locations: [Location] = [
    .init(
      folder: claudeFolder, name: "managed-settings.json", label: "Managed settings",
      readers: [.claude], note: "Overrides user, project and command-line settings."),
    .init(
      folder: claudeFolder, name: "CLAUDE.md", label: "Managed instructions", readers: [.claude],
      note: "Read in every session, before user and project instructions."),
    .init(
      folder: claudeFolder, name: "managed-mcp.json", label: "Managed MCP servers",
      readers: [.claude], note: "Servers set by your organization."),
    .init(
      folder: "etc/codex", name: "requirements.toml", label: "Requirements", readers: [.codex],
      note: "Limits on approvals and sandboxing that users can't override."),
    .init(
      folder: "etc/codex", name: "managed_config.toml", label: "Managed defaults",
      readers: [.codex], note: "Replaces values from config.toml when Codex starts."),
  ]
  static let profileDomains: [(domain: String, readers: [Harness])] = [
    ("com.anthropic.claudecode", [.claude]), ("com.openai.codex", [.codex]),
  ]

  /// Managed files that exist below `root`, which is `/` outside tests.
  public static func scan(root: URL = URL(fileURLWithPath: "/"), user: String = NSUserName())
    -> [File]
  {
    var found = [File]()
    func openFolder(_ path: String) throws -> Directory {
      // /etc is a macOS system alias. Keep all other components no-follow.
      let relative = root.path == "/" && path == "etc/codex" ? "private/etc/codex" : path
      var current = try Directory(home: root)
      for part in relative.split(separator: "/") { current = try current.child(String(part)) }
      return current
    }
    func add(
      _ folder: String, _ name: String, _ label: String, _ readers: [Harness], _ note: String
    ) {
      let directory = root.appendingPathComponent(folder, isDirectory: true)
      guard let parent = try? openFolder(folder), let info = try? parent.info(name),
        UInt32(info.st_mode) & 0o170000 == 0o100000
      else { return }
      let summary: String
      if name.hasSuffix(".md") {
        summary = "Managed instructions present. Contents hidden."
      } else if info.st_size > 1_048_576 {
        summary = "Over 1 MiB. Contents skipped."
      } else if let file = try? parent.head(name, limit: 1_048_576) {
        summary = describe(name, file.data)
      } else {
        summary = "Unable to read settings."
      }
      found.append(
        File(
          path: directory.appendingPathComponent(name).path, label: label, readers: readers,
          note: note, detail: summary))
    }
    for location in locations {
      add(location.folder, location.name, location.label, location.readers, location.note)
      // Claude Code merges drop-in files after managed-settings.json, alphabetically.
      if location.name == "managed-settings.json" {
        let drop = location.folder + "/managed-settings.d"
        let names =
          (try? openFolder(drop).names(limit: 256)) ?? []
        for name in names.sorted() where name.hasSuffix(".json") && !name.hasPrefix(".") {
          add(
            drop, name, "Managed settings (drop-in)", location.readers,
            "Merged after managed-settings.json, in name order.")
        }
      }
    }
    for (domain, readers) in profileDomains {
      for folder in [profiles, profiles + "/" + user] {
        add(
          folder, domain + ".plist", "Configuration profile", readers,
          "Installed by device management. Takes precedence over every settings file.")
      }
    }
    return found
  }

  /// Which settings a file sets, by key name only.
  static func describe(_ name: String, _ data: Data) -> String {
    var keys = [String]()
    if name.hasSuffix(".json") {
      guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        return "Not valid JSON. The tool may ignore this file."
      }
      keys = object.keys.sorted()
    } else if name.hasSuffix(".plist") {
      guard
        let object = try? PropertyListSerialization.propertyList(from: data, format: nil)
          as? [String: Any]
      else { return "Not a readable profile." }
      keys = object.keys.sorted()
    } else if name.hasSuffix(".toml") {
      keys = tomlKeys(String(decoding: data, as: UTF8.self))
    } else {
      return "Contents hidden."
    }
    guard !keys.isEmpty else { return "Empty" }
    let shown = keys.prefix(8).joined(separator: ", ")
    return "Sets " + shown + (keys.count > 8 ? " and \(keys.count - 8) more" : "")
  }

  /// Top-level keys and table names, in order, without their values.
  static func tomlKeys(_ text: String) -> [String] {
    var keys = [String]()
    var inTable = false
    // Lines inside a multi-line array or string are values, never keys.
    var open = 0
    var quote: String?
    func count(_ text: Substring, _ mark: String) -> Int {
      text.components(separatedBy: mark).count - 1
    }
    for raw in text.split(separator: "\n") {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if let mark = quote {
        if count(line[...], mark) % 2 == 1 { quote = nil }
        continue
      }
      if open > 0 {
        open = max(0, open + count(line[...], "[") - count(line[...], "]"))
        continue
      }
      guard !line.isEmpty, !line.hasPrefix("#") else { continue }
      var key: String?
      if line.hasPrefix("[") {
        inTable = true
        let name = line.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        key = name.split(separator: ".").first.map(String.init)
      } else if let equals = line.firstIndex(of: "=") {
        let value = line[line.index(after: equals)...]
        for mark in ["\"\"\"", "'''"] where count(value, mark) % 2 == 1 { quote = mark }
        open = max(0, count(value, "[") - count(value, "]"))
        if !inTable {
          key = line[..<equals].trimmingCharacters(in: .whitespaces)
            .split(separator: ".").first.map(String.init)
        }
      }
      if let key = key?.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")),
        key.wholeMatch(of: #/[A-Za-z0-9_-]+/#) != nil, !keys.contains(key)
      {
        keys.append(key)
      }
    }
    return keys
  }
}
