import Darwin
import Foundation
import SkillInventory

/// A one-time copy of an HTTPS address. Never serialize a source entry into another file.
public struct MCPSync: Identifiable, Sendable {
  public enum Status: String, Sendable {
    case missing = "Missing"
    case different = "Address differs"
    case synced = "Synced"
    case unsupported = "Manual review"
  }
  public struct Destination: Identifiable, Sendable {
    public let id: String
    public let readers: String
    public let status: Status
    public let detail: String
    public let preview: String?
    fileprivate let before: String?
    fileprivate let after: String?
    public var selectable: Bool { after != nil }
  }

  public let id = UUID()
  public let name: String
  public let endpoint: String
  public let source: String
  public let destinations: [Destination]
  private let home: URL
  private let original: String

  public init(home: URL, file: ServerFile, name: String) throws {
    guard !file.manual, let address = file.entries[name], Self.safe(address),
      file.entries.keys.filter({ $0.lowercased() == name.lowercased() }).count == 1
    else { throw HubError("Choose a unique HTTPS server without credentials or placeholders.") }
    try ShareSafety.check(name, location: "server name")
    _ = try file.changing(name, to: address)
    self.home = home
    self.name = name
    endpoint = address
    source = file.id
    original = file.original
    var seen = Set([file.id, file.target.configurationPath])
    destinations = MCPTarget.allCases.compactMap { target in
      guard seen.insert(target.configurationPath).inserted else { return nil }
      return Self.plan(home: home, target: target, name: name, address: address)
    }
  }

  private static func safe(_ address: String) -> Bool {
    let decoded = address.removingPercentEncoding ?? address
    return MCPConfig.endpointComponents(address) != nil
      && decoded.rangeOfCharacter(
        from: CharacterSet(charactersIn: "{}$\\").union(.controlCharacters)) == nil
      && (try? ShareSafety.check(decoded, location: "server address")) != nil
  }

  private static func plan(home: URL, target: MCPTarget, name: String, address: String)
    -> Destination
  {
    let path = target.configurationPath
    func blocked(_ reason: String) -> Destination {
      Destination(
        id: path, readers: target.readers, status: .unsupported, detail: reason,
        preview: nil, before: nil, after: nil)
    }
    do {
      if target == .opencode, try ContextShare.read(home: home, path: "opencode.jsonc") != nil {
        return blocked("Review opencode.jsonc in the editor first.")
      }
      let template = try MCPConfig(target: target, name: name, endpoint: address)
      let before = try ContextShare.read(home: home, path: path)
      var preview = template.text
      var after = template.text
      var status = Status.missing
      var detail = before == nil ? "Create file" : "Add entry"
      if let before {
        let file = ServerFile(target: target, path: path, text: before)
        if target == .codex {
          // Unusual dotted or quoted tables may attach credentials to this server.
          for line in before.components(separatedBy: .newlines) {
            let row = line.trimmingCharacters(in: .whitespaces)
            if !row.hasPrefix("#") && row.contains("mcp_servers")
              && row.range(of: #"^\[mcp_servers\.[A-Za-z0-9_-]+\]$"#, options: .regularExpression)
                == nil
            {
              return blocked("Review custom MCP tables in the editor.")
            }
          }
        }
        guard !file.manual else { return blocked("Review the file format or comments.") }
        if file.entries.keys.contains(where: { $0 != name && $0.lowercased() == name.lowercased() })
        {
          return blocked("A server name differs only in capitalization.")
        }
        if let old = file.entries[name] {
          guard safe(old) else { return blocked("Local, custom or protected entry.") }
          if target != .codex {
            var map = try ServerFile.object(before)
            for key in file.keys { map = map[key] as? ServerFile.Object ?? [:] }
            guard let entry = map[name] as? ServerFile.Object,
              Set(entry.keys).isSubset(of: [file.endpointKey, "type"]),
              entry["type"] == nil
                || (entry["type"] as? String) == (target == .opencode ? "remote" : "http")
            else { return blocked("Custom options or authentication. Edit manually.") }
          }
          status = .different
          detail = "Replace " + old
        }
        after = try file.changing(name, to: address)
        if target != .codex, file.entries[name] != nil {
          // A replacement retains any existing transport discriminator.
          var map = try ServerFile.object(after)
          for key in file.keys { map = map[key] as? ServerFile.Object ?? [:] }
          guard let entry = map[name] as? ServerFile.Object else {
            return blocked("Review this entry manually.")
          }
          var snippet: ServerFile.Object = [name: entry]
          for key in file.keys.reversed() { snippet = [key: snippet] }
          preview = String(
            decoding: try JSONSerialization.data(
              withJSONObject: snippet,
              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
        }
        if file.entries[name] == address {
          return Destination(
            id: path, readers: target.readers, status: .synced,
            detail: "Same HTTPS address", preview: nil, before: nil, after: nil)
        }
      }
      try ContextShare.validate(path: path, text: after)
      guard after.utf8.count <= 4_194_304,
        ServerFile(target: target, path: path, text: after).entries[name] == address
      else { return blocked("This entry cannot be converted safely.") }
      return Destination(
        id: path, readers: target.readers, status: status, detail: detail,
        preview: preview, before: before, after: after)
    } catch { return blocked("Unsupported settings, comments or inaccessible file.") }
  }

  private func verify(_ path: String, _ snapshot: String?) throws {
    guard
      try ContextShare.read(home: home, path: path).map({ Data($0.utf8) })
        == snapshot.map({ Data($0.utf8) })
    else { throw HubError("\(path) changed. Reopen Sync to review the current files.") }
  }

  public struct Receipt: Sendable {
    fileprivate let home: URL
    fileprivate let changes: [Destination]
    public let backups: [String]
    public var paths: [String] { changes.map(\.id) }
    public func undo() throws {
      for change in changes {
        let bytes = try ContextShare.read(home: home, path: change.id).map { Data($0.utf8) }
        guard
          bytes == change.before.map({ Data($0.utf8) })
            || bytes == change.after.map({ Data($0.utf8) })
        else {
          throw HubError("Undo stopped because \(change.id) changed. Review the current file.")
        }
      }
      for change in changes.reversed() {
        let current = try ContextShare.read(home: home, path: change.id)
        if current.map({ Data($0.utf8) }) == change.before.map({ Data($0.utf8) }) { continue }
        if let before = change.before {
          try ContextShare.save(home: home, path: change.id, before: change.after, text: before)
        } else {
          try MCPSync.removeCreated(home: home, path: change.id, expected: change.after!)
        }
      }
    }
  }

  public func apply(_ paths: Set<String>) throws -> Receipt {
    let selected = destinations.filter { paths.contains($0.id) && $0.selectable }
    guard !paths.isEmpty, selected.count == paths.count else {
      throw HubError("Choose available destinations.")
    }
    try verify(source, original)
    for change in selected {
      try verify(change.id, change.before)
      if change.id == MCPTarget.opencode.configurationPath { try verify("opencode.jsonc", nil) }
    }
    var completed: [Destination] = []
    var backups: [String] = []
    do {
      for change in selected {
        if let backup = try ContextShare.save(
          home: home, path: change.id, before: change.before, text: change.after!)
        {
          backups.append(backup)
        }
        completed.append(change)
      }
    } catch {
      let receipt = Receipt(home: home, changes: completed, backups: backups)
      do { try receipt.undo() } catch {
        throw HubError(
          "Sync stopped. Check \(receipt.paths.joined(separator: ", ")) and the library’s replaced folder before retrying."
        )
      }
      throw error
    }
    return Receipt(home: home, changes: completed, backups: backups)
  }

  // Move the file aside and verify its actual bytes before removing it.
  private static func removeCreated(home: URL, path: String, expected: String) throws {
    var parts = path.split(separator: "/").map(String.init)
    let name = parts.removeLast()
    var parent = try Directory(home: home)
    for part in parts { parent = try parent.child(part) }
    let temporary = ".hub-" + UUID().uuidString
    let message = "Cannot undo \(path). Check for newer edits."
    guard try parent.readFile(name, limit: 4_194_304).0 == Data(expected.utf8),
      renameatx_np(parent.fd, name, parent.fd, temporary, UInt32(RENAME_EXCL)) == 0
    else { throw HubError(message) }
    guard (try? parent.readFile(temporary, limit: 4_194_304).0) == Data(expected.utf8),
      unlinkat(parent.fd, temporary, 0) == 0
    else {
      guard renameatx_np(parent.fd, temporary, parent.fd, name, UInt32(RENAME_EXCL)) == 0 else {
        throw HubError("Check \(temporary) beside \(path) before retrying.")
      }
      throw HubError(message)
    }
    try parent.flush()
  }
}
