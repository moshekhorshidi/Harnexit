import Foundation
import Darwin

/// Harnesses whose project MCP configuration Harness Hub can write.
///
/// Antigravity and OpenCode are left out until their formats settle: Antigravity
/// stores MCP servers in its own profiles rather than Gemini CLI's settings.json,
/// and OpenCode V2 moved servers under `mcp.servers`.
public enum MCPTarget: String, CaseIterable, Identifiable {
    case claude = "Claude Code", cursor = "Cursor", codex = "Codex"
    public var id: Self { self }
}

public struct MCPConfig {
    public let text: String
    public let relativePath: String
    public init(target: MCPTarget, name: String, endpoint: String) throws {
        guard !name.isEmpty, name.count <= 64,
              name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }),
              let url = URLComponents(string: endpoint), url.scheme == "https", !(url.host ?? "").isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              !endpoint.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            throw HubError("Enter a server name using letters, digits, hyphens or underscores and a credential-free HTTPS endpoint.")
        }
        switch target {
        case .codex:
            relativePath = ".codex/config.toml"
            guard let normalized = url.url?.absoluteString, !normalized.contains("\\"), !normalized.contains("\"") else { throw HubError("Invalid endpoint.") }
            text = "[mcp_servers.\(name)]\nurl = \"\(normalized)\"\n"
        case .claude, .cursor:
            relativePath = target == .claude ? ".mcp.json" : ".cursor/mcp.json"
            var server = ["url": endpoint]
            if target == .claude { server["type"] = "http" }
            let json = try JSONSerialization.data(withJSONObject: ["mcpServers": [name: server]], options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
            text = String(decoding: json, as: UTF8.self) + "\n"
        }
    }
    public func create(in project: URL) throws {
        let parts = relativePath.split(separator: "/").map(String.init)
        var parent = try Directory(home: project)
        for part in parts.dropLast() { parent = try parent.child(part, create: true) }
        let stage = ".hub-" + UUID().uuidString
        try parent.writeNew(stage, Data(text.utf8))
        defer { unlinkat(parent.fd, stage, 0) }
        guard renameatx_np(parent.fd, stage, parent.fd, parts.last!, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw HubError("This configuration already exists. Copy the reviewed entry to merge it yourself.") }
            try check(false, "Create project configuration")
            return
        }
        try parent.flush()
    }
}
