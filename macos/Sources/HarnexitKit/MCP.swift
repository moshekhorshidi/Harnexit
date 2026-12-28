import Darwin
import Foundation
import SkillInventory

public enum MCPTarget: String, CaseIterable, Identifiable, Sendable {
  case claude = "Claude Code"
  case cursor = "Cursor"
  case codex = "Codex"
  case pi = "Pi"
  case opencode = "OpenCode"
  case copilot = "GitHub Copilot"
  case antigravity = "Antigravity"
  case antigravityCLI = "Antigravity CLI"
  public static func available(in home: URL) -> [Self] {
    ContextShare.userScope(home) ? [.codex, .cursor] : allCases
  }
  public var readers: String {
    Self.allCases.filter { $0.configurationPath == configurationPath }.map(\.rawValue).joined(
      separator: ", ")
  }
  public var id: Self { self }
  public var configurationPath: String {
    switch self {
    case .antigravity, .antigravityCLI: return ".agents/mcp_config.json"
    case .pi: return ".pi/mcp.json"
    case .opencode: return "opencode.json"
    case .claude, .copilot: return ".mcp.json"
    case .cursor: return ".cursor/mcp.json"
    case .codex: return ".codex/config.toml"
    }
  }
}

public struct MCPConfig: Sendable {
  public let text: String
  public let relativePath: String

  /// An HTTPS endpoint without credentials, query or fragment, or nil.
  public static func endpointComponents(_ endpoint: String) -> URLComponents? {
    guard let url = URLComponents(string: endpoint), url.scheme == "https",
      !(url.host ?? "").isEmpty, url.user == nil, url.password == nil, url.query == nil,
      url.fragment == nil, !endpoint.contains(where: { $0.isWhitespace || $0.isNewline })
    else { return nil }
    return url
  }

  public init(target: MCPTarget, name: String, endpoint: String) throws {
    guard !name.isEmpty, name.count <= 64,
      name.utf8.allSatisfy({
        (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45
          || $0 == 95
      }),
      let url = Self.endpointComponents(endpoint)
    else {
      throw HubError(
        "Enter a server name using letters, digits, hyphens or underscores and a credential-free HTTPS endpoint."
      )
    }
    relativePath = target.configurationPath
    switch target {
    case .codex:
      guard let normalized = url.url?.absoluteString, !normalized.contains("\\"),
        !normalized.contains("\"")
      else { throw HubError("Invalid endpoint.") }
      text = "[mcp_servers.\(name)]\nurl = \"\(normalized)\"\n"
    default:
      var server = ["url": endpoint]
      if target == .opencode { server["type"] = "remote" }
      if target == .claude || target == .copilot { server["type"] = "http" }
      if target == .antigravity || target == .antigravityCLI { server = ["serverUrl": endpoint] }
      let object: [String: Any] =
        target == .opencode ? ["mcp": ["servers": [name: server]]] : ["mcpServers": [name: server]]
      let json = try JSONSerialization.data(
        withJSONObject: object,
        options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
      text = String(decoding: json, as: UTF8.self) + "\n"
    }
  }
  public func create(in project: URL) throws {
    guard MCPTarget.available(in: project).contains(where: { $0.configurationPath == relativePath })
    else {
      throw HubError("Open a project folder to create this configuration.")
    }
    let parts = relativePath.split(separator: "/").map(String.init)
    var parent = try Directory(home: project)
    for part in parts.dropLast() { parent = try parent.child(part, create: true) }
    let stage = ".hub-" + UUID().uuidString
    try parent.writeNew(stage, Data(text.utf8))
    defer { unlinkat(parent.fd, stage, 0) }
    guard renameatx_np(parent.fd, stage, parent.fd, parts.last!, UInt32(RENAME_EXCL)) == 0 else {
      if errno == EEXIST {
        throw HubError(
          "This configuration already exists. Copy the reviewed entry to merge it yourself.")
      }
      try check(false, "Create project configuration")
      return
    }
    try parent.flush()
  }
}

public struct ServerFile: Identifiable, Sendable {
  public let target: MCPTarget
  public let id: String
  public let original: String
  public var entries: [String: String] = [:]
  public var manual = false
  public var readers: String {
    id == ".github/mcp.json" ? MCPTarget.copilot.rawValue : target.readers
  }
  public static func discover(_ home: URL) -> [Self] {
    var paths = Dictionary(
      MCPTarget.available(in: home).map { ($0.configurationPath, $0) },
      uniquingKeysWith: { a, _ in a })
    if !ContextShare.userScope(home) {
      paths["opencode.jsonc"] = .opencode
      paths[".github/mcp.json"] = .copilot
    }
    return paths.keys.sorted().compactMap { path in
      guard let text = try? ContextShare.read(home: home, path: path) else { return nil }
      return Self(target: paths[path]!, path: path, text: text)
    }
  }
  /// Every configuration path Harnexit has written, including project files that
  /// earlier versions also managed in a home folder.
  static let knownPaths: [String: MCPTarget] = Dictionary(
    MCPTarget.allCases.map { ($0.configurationPath, $0) }
      + [("opencode.jsonc", .opencode), (".github/mcp.json", .copilot)],
    uniquingKeysWith: { a, _ in a })
  /// Project configuration files in a home folder, which the server list leaves out.
  public static func unlisted(in home: URL) -> [String] {
    guard ContextShare.userScope(home) else { return [] }
    let listed = Set(MCPTarget.available(in: home).map(\.configurationPath))
    return knownPaths.keys.sorted().filter { path in
      !listed.contains(path)
        && ((try? ContextShare.read(home: home, path: path)) ?? nil) != nil
    }
  }
  /// The server a Codex table belongs to. `[mcp_servers.files.env]` belongs to `files`.
  static func codexServer(_ row: String) -> (name: String, root: Bool)? {
    guard row.hasPrefix("[mcp_servers."), row.hasSuffix("]") else { return nil }
    let path = row.dropFirst(13).dropLast()
    guard
      let name = path.range(
        of: #"^("(\\.|[^"\\])*"|'[^']*'|[A-Za-z0-9_-]+)"#, options: .regularExpression)
    else { return nil }
    return (String(path[name]), name.upperBound == path.endIndex)
  }
  typealias Object = [String: Any]
  private var directOpenCode = false
  var keys: [String] {
    if target == .opencode { return directOpenCode ? ["mcp"] : ["mcp", "servers"] }
    return ["mcpServers"]
  }
  var endpointKey: String {
    target == .antigravity || target == .antigravityCLI ? "serverUrl" : "url"
  }
  static func object(_ text: String) throws -> Object {
    guard let obj = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object else {
      throw HubError("Expected a configuration object.")
    }
    return obj
  }
  public init(target: MCPTarget, path: String, text: String) {
    self.target = target
    id = path
    original = text
    do {
      try ContextShare.validate(path: path, text: text)
      if target == .codex {
        var current: String?
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }) {
          let row = line.trimmingCharacters(in: .whitespaces)
          if row.hasPrefix("[") {
            current = nil
            if let server = Self.codexServer(row) {
              if server.root { current = server.name }
              entries[server.name] = entries[server.name] ?? ""
            }
          } else if let current, row.hasPrefix("url"), let eq = row.firstIndex(of: "="),
            row[..<eq].trimmingCharacters(in: .whitespaces) == "url",
            let url = try? JSONDecoder().decode(
              String.self, from: Data(row[row.index(after: eq)...].utf8)),
            MCPConfig.endpointComponents(url) != nil
          {
            entries[current] = url
          }
        }
        return
      }
      let cleaned = target == .opencode ? withoutJSONComments(text) : text
      if target == .opencode && (try? Self.object(text)) == nil { manual = true }
      var object = try Self.object(cleaned)
      // Existing OpenCode projects also store named servers directly under mcp.
      if target == .opencode, let map = object["mcp"] as? Object, map["servers"] == nil {
        directOpenCode = map.values.allSatisfy { value in
          guard let server = value as? Object else { return false }
          return server["url"] is String || server["command"] != nil
        }
      }
      for key in keys {
        guard let child = object[key] else {
          if key == "servers" && !object.isEmpty { manual = true }
          return
        }
        guard let map = child as? Object else {
          manual = true
          return
        }
        object = map
      }
      for (name, value) in object {
        let server = value as? Object
        let url = server?[endpointKey] as? String ?? ""
        entries[name] =
          MCPConfig.endpointComponents(url) != nil && server?["command"] == nil ? url : ""
      }
    } catch { manual = true }
  }
  public func changing(_ name: String, to endpoint: String?) throws -> String {
    try changing(name, to: endpoint, sortingAll: false)
  }
  /// `sortingAll` reproduces how 0.7.1 and earlier wrote OpenCode files, so a server
  /// they moved to Trash can still be matched with the file they left behind.
  func changing(_ name: String, to endpoint: String?, sortingAll: Bool) throws -> String {
    let fallback = HubError("Use the file editor to preserve this configuration.")
    guard !manual else { throw fallback }
    let config = try MCPConfig(
      target: target, name: name, endpoint: endpoint ?? "https://example.org")
    if target == .codex {
      guard !original.contains("\"\"\""), !original.contains("'''"), !original.contains("\\") else {
        throw fallback
      }
      let header = "[mcp_servers." + name + "]"
      let newline = original.contains("\r\n") ? "\r\n" : "\n"
      var lines = original.components(separatedBy: newline)
      let matches = lines.indices.filter {
        lines[$0].trimmingCharacters(in: .whitespaces) == header
      }
      if matches.isEmpty, endpoint != nil, !original.contains("mcp_servers." + name),
        !original.contains("mcp_servers =")
      {
        return original + newline + config.text.replacingOccurrences(of: "\n", with: newline)
      }
      guard matches.count == 1, let start = matches.first,
        !original.contains("mcp_servers." + name + ".")
      else { throw fallback }
      let end =
        lines.indices.dropFirst(start + 1).first {
          lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("[")
        } ?? lines.count
      let fields = (start + 1..<end).filter {
        !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty
          && !lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("#")
      }
      guard fields.count == 1, let index = fields.first, entries[name] != "",
        !lines[index].contains("#")
      else { throw fallback }
      if endpoint != nil {
        lines[index] = String(config.text.split(separator: "\n")[1])
      } else {
        lines.remove(at: index)
        lines.remove(at: start)
      }
      return lines.joined(separator: newline)
    }
    // Only rewrite strict JSON with unique keys. Leave JSONC comments in the editor.
    var root = try Self.object(original)
    let keyPattern = try NSRegularExpression(pattern: #""(?:[^"\\]|\\.)*"\s*:"#)
    func count(_ value: Any) -> Int {
      if let map = value as? Object { return map.count + map.values.map(count).reduce(0, +) }
      if let array = value as? [Any] { return array.map(count).reduce(0, +) }
      return 0
    }
    guard
      keyPattern.numberOfMatches(in: original, range: NSRange(original.startIndex..., in: original))
        == count(root)
    else { throw fallback }
    func update(_ map: inout Object, _ path: ArraySlice<String>, _ sample: Object) throws {
      if let key = path.first {
        var child = map[key] as? Object ?? [:]
        guard let template = sample[key] as? Object else { throw fallback }
        try update(&child, path.dropFirst(), template)
        map[key] = child
      } else if let endpoint {
        if var entry = map[name] as? Object {
          guard entries[name] != "", entry["command"] == nil else { throw fallback }
          entry[endpointKey] = endpoint
          map[name] = entry
        } else if map[name] == nil {
          map[name] = sample[name]
        } else {
          throw fallback
        }
      } else {
        map.removeValue(forKey: name)
      }
    }
    var sample = try Self.object(config.text)
    if directOpenCode {
      guard let servers = (sample["mcp"] as? Object)?["servers"] as? Object else { throw fallback }
      sample["mcp"] = servers
    }
    try update(&root, keys[...], sample)
    if target == .opencode && !sortingAll { return try replacingMCP(root) }
    return String(
      decoding: try JSONSerialization.data(
        withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
      as: UTF8.self) + "\n"
  }
}
