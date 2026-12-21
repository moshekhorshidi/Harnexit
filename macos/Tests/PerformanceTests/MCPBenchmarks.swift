import Foundation
import HarnexitKit
import Testing

/// MCP connection tests against servers inside the test process: thousands of
/// tools, replies that are too large or malformed, a server that never
/// answers, cancellation and many checks at once. Nothing leaves the machine.
@Suite(.serialized, .enabled(if: Perf.enabled)) struct MCPBenchmarks {
  static func probe(timeout: TimeInterval = 5, deadline: TimeInterval = 10) -> MCPProbe {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [PerfMCPServer.self]
    return MCPProbe(configuration: configuration, timeout: timeout, deadline: deadline)
  }

  @Test func largeToolLists() async {
    for count in [100, 1_000, 5_000, 10_000] {
      let host = "tools-\(count).perf.test"
      PerfMCPServer.serve(host, .tools(count))
      var report: MCPConnectionReport?
      let stats = await sample(iterations: 5) {
        report = await Self.probe().check(endpoint: "https://\(host)/mcp")
      }
      Report.record(
        "Connection test with \(count) tools", area: "MCP", stats: stats,
        goal: report?.tools?.count == count ? .atMost(1_000, .p95) : .gap,
        note: "\(report?.tools?.count ?? 0) tools listed; " + (report?.title ?? ""))
    }
  }

  @Test func badReplies() async {
    PerfMCPServer.serve("large.perf.test", .raw(String(repeating: "x", count: 2_200_000)))
    PerfMCPServer.serve("malformed.perf.test", .raw(#"{"jsonrpc":"2.0","id":1,"result":"#))
    for (label, host) in [("oversized reply (2 MB)", "large"), ("malformed reply", "malformed")] {
      var report: MCPConnectionReport?
      let ms = await timedAsync {
        report = await Self.probe().check(endpoint: "https://\(host).perf.test/mcp")
      }.1
      Report.record(
        "Connection test, " + label, area: "MCP", value: ms,
        goal: report?.outcome == .failed ? .atMost(1_000, .value) : .gap,
        note: (report?.title ?? "") + ": " + (report?.message.prefix(100) ?? ""))
    }
  }

  /// A server that accepts the request and never answers must not hold the
  /// test past its deadline.
  @Test func unresponsiveServer() async {
    PerfMCPServer.serve("silent.perf.test", .silent)
    var report: MCPConnectionReport?
    let ms = await timedAsync {
      report = await Self.probe(timeout: 2, deadline: 3).check(
        endpoint: "https://silent.perf.test/mcp")
    }.1
    Report.record(
      "Connection test, server never answers", area: "MCP", value: ms,
      goal: .atMost(3_500, .value),
      note: "deadline 3 s; " + (report?.message.prefix(100) ?? ""))
    #expect(report?.outcome == .failed)
  }

  @Test func cancellation() async {
    PerfMCPServer.serve("cancel.perf.test", .silent)
    let task = Task { await Self.probe().check(endpoint: "https://cancel.perf.test/mcp") }
    try? await Task.sleep(for: .milliseconds(100))
    let (report, ms) = await timedAsync { () async -> MCPConnectionReport in
      task.cancel()
      return await task.value
    }
    Report.record(
      "Cancel a running connection test", area: "MCP", value: ms, goal: .atMost(500, .value),
      note: report.message.prefix(100).description)
  }

  @Test func manyChecksAtOnce() async {
    PerfMCPServer.serve("busy.perf.test", .tools(50))
    let probe = Self.probe()
    let (connected, ms) = await timedAsync { () async -> Int in
      await withTaskGroup(of: Bool.self) { group in
        for _ in 0..<100 {
          group.addTask {
            await probe.check(endpoint: "https://busy.perf.test/mcp").outcome == .connected
          }
        }
        var count = 0
        for await ok in group where ok { count += 1 }
        return count
      }
    }
    Report.record(
      "100 connection tests at once", area: "MCP", value: ms, goal: .atMost(10_000, .value),
      note: "\(connected) of 100 connected")
    #expect(connected == 100)
  }

  /// Addresses with credentials are refused, and the probe never sends any.
  @Test func noCredentials() async {
    let secret = "perf-secret-value-123"
    let report = await Self.probe().check(
      endpoint: "https://user:\(secret)@tools-100.perf.test/mcp")
    let leaked = report.lines.joined(separator: "\n").contains(secret)
    PerfMCPServer.serve("auth.perf.test", .tools(5))
    _ = await Self.probe().check(endpoint: "https://auth.perf.test/mcp")
    let sent = PerfMCPServer.requests("auth.perf.test").contains {
      $0.value(forHTTPHeaderField: "Authorization") != nil
        || $0.value(forHTTPHeaderField: "Cookie") != nil
    }
    Report.record(
      "Credentials repeated or sent", area: "MCP", unit: "count",
      value: Double((leaked ? 1 : 0) + (sent ? 1 : 0)), goal: .atMost(0, .value),
      note: "Address with a password: \(report.outcome == .failed ? "refused" : "accepted")")
    #expect(report.outcome == .failed)
    #expect(!leaked)
    #expect(!sent)
  }
}

/// Answers MCP requests inside the test process. Each host has its own behaviour.
final class PerfMCPServer: URLProtocol {
  enum Behaviour {
    case tools(Int)
    case raw(String)
    case silent
  }
  private static let lock = NSLock()
  nonisolated(unsafe) private static var behaviours: [String: Behaviour] = [:]
  nonisolated(unsafe) private static var seen: [String: [URLRequest]] = [:]
  nonisolated(unsafe) private static var lists: [Int: String] = [:]

  static func serve(_ host: String, _ behaviour: Behaviour) {
    lock.withLock { behaviours[host] = behaviour }
  }
  static func requests(_ host: String) -> [URLRequest] { lock.withLock { seen[host] ?? [] } }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let host = request.url?.host ?? ""
    let behaviour = Self.lock.withLock {
      Self.seen[host, default: []].append(request)
      return Self.behaviours[host]
    }
    let method = Self.method(of: request)
    switch behaviour {
    case nil:
      client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
    case .silent:
      return
    case .raw(let body):
      reply(200, body)
    case .tools(let count):
      switch (request.httpMethod, method) {
      case ("POST", "initialize"):
        reply(
          200,
          #"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"perf","version":"1.0.0"}}}"#,
          session: "perf-session")
      case ("POST", "notifications/initialized"): reply(202, "")
      case ("POST", "tools/list"): reply(200, Self.toolList(count))
      case ("DELETE", _): reply(204, "")
      default: reply(400, "")
      }
    }
  }

  private func reply(_ status: Int, _ body: String, session: String? = nil) {
    var headers = ["Content-Type": "application/json"]
    if let session { headers["Mcp-Session-Id"] = session }
    let response = HTTPURLResponse(
      url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }

  private static func toolList(_ count: Int) -> String {
    lock.withLock {
      if let list = lists[count] { return list }
      let tools = (0..<count).map {
        #"{"name":"tool_\#($0)","description":"Looks up record \#($0) in the team service.","inputSchema":{"type":"object"}}"#
      }
      let list =
        #"{"jsonrpc":"2.0","id":2,"result":{"tools":["# + tools.joined(separator: ",") + "]}}"
      lists[count] = list
      return list
    }
  }

  private static func method(of request: URLRequest) -> String? {
    var data = request.httpBody ?? Data()
    if data.isEmpty, let stream = request.httpBodyStream {
      stream.open()
      defer { stream.close() }
      var buffer = [UInt8](repeating: 0, count: 4096)
      while stream.hasBytesAvailable {
        let read = stream.read(&buffer, maxLength: buffer.count)
        if read <= 0 { break }
        data.append(buffer, count: read)
      }
    }
    return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["method"] as? String
  }
}
