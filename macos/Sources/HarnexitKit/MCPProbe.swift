import Foundation
import SkillInventory

/// What a connection test found out about an MCP server.
public struct MCPConnectionReport: Equatable, Sendable {
  public enum Outcome: Equatable, Sendable {
    /// The server answered `initialize` as an MCP server.
    case connected
    /// The server is reachable and asks the client to sign in.
    case signInRequired
    /// The address serves the older HTTP+SSE transport, not Streamable HTTP.
    case olderTransport
    case failed
  }
  public var outcome: Outcome
  public var message: String
  public var serverName: String?
  public var serverVersion: String?
  public var protocolVersion: String?
  /// Tool names from the first `tools/list` page, when the server offers tools.
  public var tools: [String]?
  public var moreTools = false

  public var title: String {
    switch outcome {
    case .connected:
      return "Connected to "
        + ([serverName, serverVersion].compactMap { $0.map(Self.shown) }.joined(separator: " "))
    case .signInRequired: return "Reachable. Sign-in required"
    case .olderTransport: return "Reachable. Older transport"
    case .failed: return "Connection failed"
    }
  }

  /// A server chooses its names and messages, so keep them short, on one line and free of
  /// characters that could control a terminal.
  private static func shown(_ text: String) -> String {
    let line = revealingHidden(text.prefix(300)).replacingOccurrences(of: "\n", with: " ")
    return text.count > 300 ? line + "…" : line
  }

  /// Report lines for the CLI and the app.
  public var lines: [String] {
    var result = [title, Self.shown(message)]
    if let protocolVersion { result.append("MCP protocol " + Self.shown(protocolVersion)) }
    if let tools {
      let shown = tools.prefix(12).map(Self.shown).joined(separator: ", ")
      result.append(
        tools.isEmpty
          ? "No tools listed"
          : "\(tools.count)\(moreTools ? "+" : "") tool\(tools.count == 1 ? "" : "s"): " + shown
            + (tools.count > 12 ? ", …" : ""))
    }
    return result.filter { !$0.isEmpty }
  }
}

/// Tests an MCP server over the Streamable HTTP transport: it sends
/// `initialize`, lists tools when the server offers them, then ends the session.
/// It sends no credentials and refuses redirects away from HTTPS.
public struct MCPProbe: Sendable {
  public static let protocolVersion = "2025-06-18"
  static let byteLimit = 1_048_576
  let configuration: URLSessionConfiguration
  let timeout: TimeInterval
  let deadline: TimeInterval

  public init(
    configuration: URLSessionConfiguration = .ephemeral, timeout: TimeInterval = 10,
    deadline: TimeInterval = 25
  ) {
    self.configuration = configuration
    self.timeout = timeout
    self.deadline = deadline
  }

  public func check(endpoint: String) async -> MCPConnectionReport {
    guard let url = MCPConfig.endpointComponents(endpoint)?.url else {
      return Self.failure(
        "Enter an HTTPS address without a user name, password, query or fragment.")
    }
    let limit = deadline
    return await withTaskGroup(of: MCPConnectionReport?.self) { group in
      group.addTask { await self.run(url) }
      group.addTask {
        try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
        return nil
      }
      let first = await group.next() ?? nil
      group.cancelAll()
      if Task.isCancelled { return Self.failure("The test was cancelled.") }
      return first
        ?? Self.failure("The server didn't finish answering within \(Int(limit)) seconds.")
    }
  }

  /// Runs `check` for callers without an async context, such as the CLI.
  public func checkAndWait(endpoint: String) -> MCPConnectionReport {
    final class Box: @unchecked Sendable { var report: MCPConnectionReport? }
    let box = Box()
    let done = DispatchSemaphore(value: 0)
    Task.detached {
      box.report = await self.check(endpoint: endpoint)
      done.signal()
    }
    done.wait()
    return box.report!
  }

  static func failure(_ message: String) -> MCPConnectionReport {
    MCPConnectionReport(outcome: .failed, message: message)
  }

  private func run(_ url: URL) async -> MCPConnectionReport {
    let guardRedirects = MCPRedirectPolicy(origin: url)
    let session = URLSession(
      configuration: configuration, delegate: guardRedirects, delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    do {
      let initialize: [String: Any] = [
        "jsonrpc": "2.0", "id": 1, "method": "initialize",
        "params": [
          "protocolVersion": Self.protocolVersion, "capabilities": [String: Any](),
          "clientInfo": ["name": "Harnexit", "version": HarnexitVersion.current],
        ],
      ]
      let (http, reply) = try await exchange(session, url, initialize, headers: [:], replyID: 1)
      switch http.statusCode {
      case 200..<300: break
      case 401:
        return MCPConnectionReport(
          outcome: .signInRequired,
          message:
            "The server answered and asks for sign-in (HTTP 401). Claude Code, Cursor and Codex can sign in when they connect. Harnexit doesn't sign in or store credentials."
        )
      case 403:
        return Self.failure("The server refused access (HTTP 403).")
      case 300..<400:
        return Self.failure("The redirect was blocked. Enter the final HTTPS endpoint directly.")
      case 404, 405:
        if await usesOlderTransport(session, url) {
          return MCPConnectionReport(
            outcome: .olderTransport,
            message:
              "This address uses the older HTTP+SSE transport, not the Streamable HTTP transport in this configuration. Look for the server's Streamable HTTP address, often ending in /mcp."
          )
        }
        return Self.failure(
          "No MCP server answered at this address (HTTP \(http.statusCode)). Check the path.")
      default:
        return Self.failure(
          "The server answered HTTP \(http.statusCode) ("
            + HTTPURLResponse.localizedString(forStatusCode: http.statusCode) + ").")
      }
      guard let reply else {
        return Self.failure("The server answered, but not as an MCP server.")
      }
      if let error = reply["error"] as? [String: Any] {
        return Self.failure(
          "The server rejected the connection: "
            + String(describing: error["message"] ?? "unknown error")
        )
      }
      guard let result = reply["result"] as? [String: Any],
        let version = result["protocolVersion"] as? String
      else { return Self.failure("The server answered, but not as an MCP server.") }
      let info = result["serverInfo"] as? [String: Any]
      var report = MCPConnectionReport(
        outcome: .connected, message: "The server accepted an MCP session.",
        serverName: info?["name"] as? String, serverVersion: info?["version"] as? String,
        protocolVersion: version)
      var headers = ["MCP-Protocol-Version": version]
      if let id = http.value(forHTTPHeaderField: "Mcp-Session-Id") {
        headers["Mcp-Session-Id"] = id
      }
      _ = try? await exchange(
        session, url, ["jsonrpc": "2.0", "method": "notifications/initialized"], headers: headers,
        replyID: nil)
      if (result["capabilities"] as? [String: Any])?["tools"] != nil,
        case (let listed, let list)? = try? await exchange(
          session, url, ["jsonrpc": "2.0", "id": 2, "method": "tools/list"], headers: headers,
          replyID: 2),
        (200..<300).contains(listed.statusCode),
        let page = list?["result"] as? [String: Any],
        let tools = page["tools"] as? [[String: Any]]
      {
        report.tools = tools.compactMap { $0["name"] as? String }
        report.moreTools = page["nextCursor"] != nil
      } else if (result["capabilities"] as? [String: Any])?["tools"] != nil {
        report.message += " The tool list was unavailable, invalid or larger than 4 MiB."
      }
      if let id = headers["Mcp-Session-Id"] {
        // Ending the session is optional for the server, so the answer is ignored.
        var end = URLRequest(url: url, timeoutInterval: timeout)
        end.httpMethod = "DELETE"
        end.setValue(id, forHTTPHeaderField: "Mcp-Session-Id")
        end.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version")
        if let (bytes, _) = try? await session.bytes(for: end) { bytes.task.cancel() }
      }
      return report
    } catch is CancellationError {
      return Self.failure("The test was cancelled.")
    } catch let error as URLError {
      return Self.failure(Self.describe(error))
    } catch {
      return Self.failure(error.localizedDescription)
    }
  }

  /// Sends one JSON-RPC message. With `replyID`, reads a JSON or event-stream
  /// bounded answer (1 MiB for initialization, 4 MiB for tools) and returns the matching response.
  private func exchange(
    _ session: URLSession, _ url: URL, _ message: [String: Any], headers: [String: String],
    replyID: Int?
  ) async throws -> (HTTPURLResponse, [String: Any]?) {
    var request = URLRequest(url: url, timeoutInterval: timeout)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
    for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
    request.httpBody = try JSONSerialization.data(withJSONObject: message)
    let (bytes, response) = try await session.bytes(for: request)
    defer { bytes.task.cancel() }
    guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
    guard let replyID, (200..<300).contains(http.statusCode) else { return (http, nil) }
    let type = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
    let limit = (replyID == 2 ? 4 : 1) * Self.byteLimit
    var read = 0
    if type.hasPrefix("text/event-stream") {
      var pending = ""
      // Bound input before decoding, even if a server never terminates its first line.
      for try await line in bytes.prefix(limit + 1).lines {
        read += line.utf8.count + 1
        guard read <= limit else { break }
        if line.hasPrefix("data:") {
          pending += line.dropFirst(5).trimmingCharacters(in: .whitespaces)
          guard let parsed = Self.parse(Data(pending.utf8)) else { continue }
          pending = ""
          if let reply = Self.response(parsed, id: replyID) { return (http, reply) }
        } else if line.hasPrefix("event:") || line.hasPrefix("id:") {
          pending = ""
        }
      }
      return (http, nil)
    }
    var data = Data()
    for try await byte in bytes {
      data.append(byte)
      guard data.count <= limit else { return (http, nil) }
    }
    return (http, Self.parse(data).flatMap { Self.response($0, id: replyID) })
  }

  private func usesOlderTransport(_ session: URLSession, _ url: URL) async -> Bool {
    var request = URLRequest(url: url, timeoutInterval: min(timeout, 5))
    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    guard let (bytes, response) = try? await session.bytes(for: request) else { return false }
    defer { bytes.task.cancel() }
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
      http.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("text/event-stream")
        == true
    else { return false }
    var count = 0
    do {
      for try await line in bytes.prefix(Self.byteLimit).lines {
        if line.hasPrefix("event:") {
          return line.dropFirst(6).trimmingCharacters(in: .whitespaces) == "endpoint"
        }
        count += 1
        if count > 20 { break }
      }
    } catch {}
    return false
  }

  private static func parse(_ data: Data) -> Any? {
    try? JSONSerialization.jsonObject(with: data)
  }

  private static func response(_ value: Any, id: Int) -> [String: Any]? {
    let messages = (value as? [Any]) ?? [value]
    return messages.lazy.compactMap { $0 as? [String: Any] }.first {
      ($0["id"] as? Int) == id && ($0["result"] != nil || $0["error"] != nil)
    }
  }

  static func describe(_ error: URLError) -> String {
    switch error.code {
    case .notConnectedToInternet: return "This Mac is offline."
    case .cannotFindHost, .dnsLookupFailed: return "The server name couldn't be found."
    case .cannotConnectToHost: return "The server refused the connection."
    case .timedOut: return "The server didn't answer in time."
    case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
      .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected:
      return "The secure connection failed. The server's certificate isn't trusted."
    case .networkConnectionLost: return "The connection was lost."
    default: return error.localizedDescription
    }
  }
}

/// Keep session identifiers and requests within the origin the user chose.
final class MCPRedirectPolicy: NSObject, URLSessionTaskDelegate {
  let origin: URL
  init(origin: URL) { self.origin = origin }

  func permits(_ target: URL) -> Bool {
    guard MCPConfig.endpointComponents(target.absoluteString) != nil else { return false }
    return origin.host?.lowercased() == target.host?.lowercased()
      && (origin.port ?? 443) == (target.port ?? 443)
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(request.url.map(permits) == true ? request : nil)
  }
}
