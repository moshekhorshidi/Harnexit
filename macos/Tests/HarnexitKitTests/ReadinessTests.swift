import Foundation
import SkillInventory
import Testing

@testable import HarnexitKit

@Test func markdownHeaderHasBoundedParsing() throws {
  for header in [
    "a: &a [x]\nb: [*a, *a]",
    "a: " + String(repeating: "[", count: 65) + String(repeating: "]", count: 65),
    "a: " + String(repeating: "x", count: 65536),
  ] {
    let text = "---\nname: demo\ndescription: safe\n" + header + "\n---\nBody"
    #expect(throws: HubError.self) { try ContextShare.validate(path: "demo.md", text: text) }
    #expect(throws: HubError.self) { try validateDocument(Data(text.utf8), name: "demo") }
    #expect(skillSummary(text) == nil)
  }
  let ordinary = "---\r\nname: demo\r\ndescription: 'Use * for a wildcard'\r\n---\r\nBody"
  try validateDocument(Data(ordinary.utf8), name: "demo")
  #expect(skillSummary(ordinary) == "Use * for a wildcard")
}

@Test func openCodePreservesOrderedSettings() throws {
  let rules = #""permission": {"bash": {"git *": "allow", "git push": "deny"}}"#
  let server = #"{"demo":{"type":"remote","url":"https://example.org"}}"#
  for section in ["", ",\"mcp\":" + server, #","m\u0063p":{"servers":"# + server + "}"] {
    let text = "{" + rules + section + #","agent":{"note":"} \"mcp\" {"}}"#
    let file = ServerFile(target: .opencode, path: "opencode.json", text: text)
    let updated = try file.changing("demo", to: "https://example.org/new")
    #expect(updated.contains(rules))
    let edited = ServerFile(target: .opencode, path: file.id, text: updated)
    #expect(edited.entries["demo"] == "https://example.org/new")
    let removed = try edited.changing("demo", to: nil)
    #expect(removed.contains(rules))
    #expect(ServerFile(target: .opencode, path: file.id, text: removed).entries.isEmpty)
  }
}

@Test func longPreviewIncludesLineEnd() throws {
  let text = String(repeating: "a", count: 500) + " important suffix"
  let preview = try #require(textPreview(before: nil, after: Data(text.utf8)))
  #expect(preview.contains(text))
}

@Test func projectScopeAndWindowsPermissions() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? fm.removeItem(at: root) }
  for folder in [".claude/projects", ".codex"] {
    try fm.createDirectory(
      at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
  }
  #expect(!ContextShare.userScope(root))
  #expect(MCPTarget.available(in: root).contains(.claude))
  #expect(MCPTarget.available(in: fm.homeDirectoryForCurrentUser) == [.codex, .cursor])
  let path = ".codex/config.toml"
  let text =
    "model = \"test\"\r\nsandbox_mode = \"danger-full-access\"\r\n[mcp_servers.demo]\r\nurl = \"https://example.org\"\r\n"
  try ContextShare.validate(path: path, text: text)
  try Data(text.utf8).write(to: root.appendingPathComponent(path))
  let inventory = try discoverContext(home: root)
  #expect(
    inventory.items.contains { $0.kind == .permissions && $0.detail.contains("danger-full-access") }
  )
  let file = ServerFile(target: .codex, path: path, text: text)
  #expect(file.entries["demo"] == "https://example.org")
  let updated = try file.changing("demo", to: "https://example.com")
  #expect(updated.contains("https://example.com\"\r\n"))
}
