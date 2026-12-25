import Foundation
import Testing

@testable import HarnexitKit

/// Answers requests inside the test process, so connection tests stay offline.
/// Each test uses its own host name, so tests can run in parallel.
final class FakeMCPServer: URLProtocol {
  struct Reply {
    var status = 200
    var headers: [String: String] = [:]
    var body = ""
  }
  typealias Handler = (_ method: String, _ message: [String: Any]?, _ request: URLRequest) -> Reply
  static let lock = NSLock()
  static var handlers: [String: Handler] = [:]
  static var seen: [String: [URLRequest]] = [:]

  static func serve(_ host: String, _ handler: @escaping Handler) {
    lock.withLock { handlers[host] = handler }
  }
  static func requests(_ host: String) -> [URLRequest] { lock.withLock { seen[host] ?? [] } }
  static var probe: MCPProbe {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [FakeMCPServer.self]
    return MCPProbe(configuration: configuration, timeout: 5, deadline: 10)
  }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let host = request.url?.host ?? ""
    let handler = Self.lock.withLock {
      Self.seen[host, default: []].append(request)
      return Self.handlers[host]
    }
    guard let handler else {
      client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
      return
    }
    let message =
      (try? JSONSerialization.jsonObject(with: Self.body(of: request))) as? [String: Any]
    let reply = handler(request.httpMethod ?? "GET", message, request)
    let response = HTTPURLResponse(
      url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
      headerFields: reply.headers)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  static func body(of request: URLRequest) -> Data {
    if let data = request.httpBody { return data }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
      let count = stream.read(&buffer, maxLength: buffer.count)
      if count <= 0 { break }
      data.append(buffer, count: count)
    }
    return data
  }
}

let json = ["Content-Type": "application/json"]

@Suite struct MCPProbeTests {
  @Test func redirectStaysOnTheApprovedOrigin() throws {
    let policy = MCPRedirectPolicy(origin: try #require(URL(string: "https://docs.test/mcp")))
    #expect(policy.permits(try #require(URL(string: "https://docs.test:443/mcp/"))))
    for address in [
      "https://other.test/mcp", "http://docs.test/mcp", "https://docs.test:8443/mcp",
      "https://docs.test/mcp?key=example", "https://user@docs.test/mcp",
    ] {
      let url = try #require(URL(string: address))
      #expect(!policy.permits(url))
    }
  }

  @Test func oversizedStreamDoesNotFallThroughToALaterReply() async {
    FakeMCPServer.serve("oversized.test") { _, _, _ in
      .init(
        headers: ["Content-Type": "text/event-stream"],
        body: ":" + String(repeating: "a", count: MCPProbe.byteLimit + 1)
          + "\ndata: " + #"{"id":1,"result":{"protocolVersion":"2025-06-18"}}"# + "\n\n")
    }
    let report = await FakeMCPServer.probe.check(endpoint: "https://oversized.test/mcp")
    #expect(report.outcome == .failed)
  }

  @Test func connectsListsToolsAndEndsTheSession() async {
    FakeMCPServer.serve("ok.test") { method, message, _ in
      switch (method, message?["method"] as? String) {
      case ("POST", "initialize"):
        return .init(
          headers: json.merging(["Mcp-Session-Id": "s-1"]) { $1 },
          body: #"""
            {"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18",
            "capabilities":{"tools":{}},"serverInfo":{"name":"docs","version":"1.2.0"}}}
            """#)
      case ("POST", "notifications/initialized"): return .init(status: 202)
      case ("POST", "tools/list"):
        return .init(
          headers: json,
          body: #"""
            {"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"search"},{"name":"fetch"}],
            "nextCursor":"page-2"}}
            """#)
      case ("DELETE", _): return .init(status: 204)
      default: return .init(status: 400)
      }
    }
    let report = await FakeMCPServer.probe.check(endpoint: "https://ok.test/mcp")
    #expect(report.outcome == .connected)
    #expect(report.title == "Connected to docs 1.2.0")
    #expect(report.protocolVersion == "2025-06-18")
    #expect(report.tools == ["search", "fetch"])
    #expect(report.lines.last == "2+ tools: search, fetch")
    let requests = FakeMCPServer.requests("ok.test")
    #expect(requests.map { $0.httpMethod } == ["POST", "POST", "POST", "DELETE"])
    #expect(
      requests[0].value(forHTTPHeaderField: "Accept") == "application/json, text/event-stream")
    #expect(requests[0].value(forHTTPHeaderField: "Authorization") == nil)
    for later in requests.dropFirst() {
      #expect(later.value(forHTTPHeaderField: "Mcp-Session-Id") == "s-1")
      #expect(later.value(forHTTPHeaderField: "MCP-Protocol-Version") == "2025-06-18")
    }
  }

  @Test func readsAnEventStreamAnswerAndSkipsOtherEvents() async {
    FakeMCPServer.serve("sse.test") { _, message, _ in
      guard message?["method"] as? String == "initialize" else { return .init(status: 202) }
      return .init(
        headers: ["Content-Type": "text/event-stream"],
        body: """
          event: message
          data: {"jsonrpc":"2.0","method":"notifications/message","params":{}}

          event: message
          data: {"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-03-26","capabilities":{},
          data: "serverInfo":{"name":"stream"}}}

          """)
    }
    let report = await FakeMCPServer.probe.check(endpoint: "https://sse.test/mcp")
    #expect(report.outcome == .connected)
    #expect(report.serverName == "stream")
    #expect(report.protocolVersion == "2025-03-26")
    #expect(report.tools == nil)
  }

  @Test func reportsSignInAndOlderTransport() async {
    FakeMCPServer.serve("auth.test") { _, _, _ in
      .init(status: 401, headers: ["WWW-Authenticate": "Bearer"])
    }
    #expect(
      await FakeMCPServer.probe.check(endpoint: "https://auth.test/mcp").outcome
        == .signInRequired)

    FakeMCPServer.serve("legacy.test") { method, _, request in
      guard method == "GET", request.value(forHTTPHeaderField: "Accept") == "text/event-stream"
      else { return .init(status: 405) }
      return .init(
        headers: ["Content-Type": "text/event-stream"],
        body: "event: endpoint\ndata: /messages?session=1\n\n")
    }
    let legacy = await FakeMCPServer.probe.check(endpoint: "https://legacy.test/sse")
    #expect(legacy.outcome == .olderTransport)
    #expect(legacy.message.contains("/mcp"))
  }

  @Test func explainsFailures() async {
    FakeMCPServer.serve("web.test") { _, _, _ in
      .init(headers: ["Content-Type": "text/html"], body: "<html>Welcome</html>")
    }
    let page = await FakeMCPServer.probe.check(endpoint: "https://web.test/")
    #expect(page.outcome == .failed)
    #expect(page.message.contains("not as an MCP server"))

    FakeMCPServer.serve("rejects.test") { _, _, _ in
      .init(
        headers: json,
        body: #"{"jsonrpc":"2.0","id":1,"error":{"code":-32602,"message":"Unsupported version"}}"#)
    }
    let rejected = await FakeMCPServer.probe.check(endpoint: "https://rejects.test/mcp")
    #expect(rejected.message.contains("Unsupported version"))

    FakeMCPServer.serve("missing.test") { _, _, _ in .init(status: 404) }
    let missing = await FakeMCPServer.probe.check(endpoint: "https://missing.test/mcp")
    #expect(missing.message.contains("HTTP 404"))

    let unknown = await FakeMCPServer.probe.check(endpoint: "https://nowhere.test/mcp")
    #expect(unknown.message == "The server name couldn't be found.")

    for invalid in [
      "http://plain.test/mcp", "https://user:pw@secret.test/", "https://q.test/?key=1",
    ] {
      let report = await FakeMCPServer.probe.check(endpoint: invalid)
      #expect(report.outcome == .failed)
      #expect(report.message.hasPrefix("Enter an HTTPS address"))
    }
    #expect(FakeMCPServer.requests("plain.test").isEmpty)
    #expect(FakeMCPServer.requests("secret.test").isEmpty)
  }
}
