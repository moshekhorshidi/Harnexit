import Foundation
import Testing

@testable import HarnexitKit

extension WorkspaceTests {
  private var syncURL: String { "https://example.org/mcp" }

  private func serverPlan() throws -> MCPSync {
    let file = try #require(ServerFile.discover(home).first { $0.id == ".mcp.json" })
    return try MCPSync(home: home, file: file, name: "docs")
  }

  private func seedServer() throws {
    try MCPConfig(target: .claude, name: "docs", endpoint: syncURL).create(in: home)
  }

  @Test func syncConvertsSharedFilesAndUndoesNewDestinations() throws {
    try seedServer()
    let plan = try serverPlan()
    #expect(plan.destinations.count == 5)
    #expect(plan.destinations.allSatisfy { $0.status == .missing && $0.selectable })
    #expect(ServerFile.discover(home).count == 1)
    let receipt = try plan.apply(Set(plan.destinations.map(\.id)))
    let files = ServerFile.discover(home)
    #expect(files.count == 6)
    for file in files {
      #expect(file.entries["docs"] == syncURL)
      let reverse = try MCPSync(home: home, file: file, name: "docs")
      #expect(reverse.destinations.allSatisfy { $0.status == .synced && !$0.selectable })
    }
    #expect(
      try String(contentsOf: path(".codex/config.toml"), encoding: .utf8).contains(
        "[mcp_servers.docs]"))
    try receipt.undo()
    #expect(ServerFile.discover(home).map(\.id) == [".mcp.json"])
  }

  @Test func syncKeepsSecretsOutOfPreviewAndBacksUpReplacedData() throws {
    let source =
      #"{"mcpServers":{"docs":{"url":"https://example.org/mcp","headers":{"Authorization":"private"}}}}"#
    let before =
      #"{"keep":true,"mcpServers":{"other":{"command":"something"},"docs":{"url":"https://old.example.org"}}}"#
    let cursor = MCPTarget.cursor.configurationPath
    try ContextShare.save(home: home, path: ".mcp.json", before: nil, text: source)
    try ContextShare.save(home: home, path: cursor, before: nil, text: before)
    let plan = try serverPlan()
    let change = try #require(plan.destinations.first { $0.id == cursor })
    #expect(change.status == .different)
    #expect(change.preview?.contains("private") == false)
    let result = try plan.apply([cursor])
    let backup = try #require(result.backups.first)
    #expect(try ContextShare.read(home: home, path: backup) == before)
    let updated = try #require(try ContextShare.read(home: home, path: cursor))
    #expect(
      updated.contains("something") && updated.contains("keep") && !updated.contains("private"))
    try result.undo()
    #expect(try ContextShare.read(home: home, path: cursor) == before)
  }

  @Test func syncRefusesProtectedOrAmbiguousFiles() throws {
    try seedServer()
    let cursor = MCPTarget.cursor.configurationPath
    let cases = [
      #"{"mcpServers":{"docs":{"command":"local"}}}"#,
      #"{"mcpServers":{"DOCS":{"url":"https://example.org"}}}"#,
      #"{"mcpServers":{"docs":{"url":"https://old.example.org","headers":{"key":"value"}}}}"#,
      #"{"mcpServers":{},"mcpServers":{}}"#, "invalid",
    ]
    for text in cases {
      try Data(text.utf8).write(to: path(cursor))
      let plan = try serverPlan()
      #expect(plan.destinations.first { $0.id == cursor }?.status == .unsupported)
      #expect(throws: (any Error).self) { try plan.apply([cursor]) }
    }
    try Data("{}".utf8).write(to: path("opencode.jsonc"))
    try fm.createSymbolicLink(at: path(".pi"), withDestinationURL: path(".cursor"))
    let plan = try serverPlan()
    #expect(plan.destinations.first { $0.id == "opencode.json" }?.status == .unsupported)
    #expect(plan.destinations.first { $0.id == ".pi/mcp.json" }?.status == .unsupported)
  }

  @Test func syncPreflightsEveryFileAndChecksUndo() throws {
    try seedServer()
    let plan = try serverPlan()
    let codex = MCPTarget.codex.configurationPath
    let cursor = MCPTarget.cursor.configurationPath
    try ContextShare.save(home: home, path: codex, before: nil, text: "# changed")
    #expect(throws: (any Error).self) { try plan.apply([cursor, codex]) }
    #expect(!fm.fileExists(atPath: path(cursor).path))
    let result = try serverPlan().apply([cursor])
    try Data("{}".utf8).write(to: path(cursor))
    #expect(throws: (any Error).self) { try result.undo() }
    #expect(try ContextShare.read(home: home, path: cursor) == "{}")
    try Data("{}".utf8).write(to: path(".mcp.json"))
    #expect(throws: (any Error).self) { try plan.apply([".pi/mcp.json"]) }
  }
}

extension WorkspaceTests {
  @Test func syncUndoProtectsAllFilesIfOneWasEdited() throws {
    try seedServer()
    let cursor = MCPTarget.cursor.configurationPath
    let codex = MCPTarget.codex.configurationPath
    let result = try serverPlan().apply([cursor, codex])
    try Data("{}".utf8).write(to: path(cursor))
    #expect(throws: (any Error).self) { try result.undo() }
    #expect(try ContextShare.read(home: home, path: codex)?.contains(syncURL) == true)
  }

  @Test func syncRejectsPlaceholderAndCustomCodexSettings() throws {
    let source = #"{"mcpServers":{"docs":{"url":"https://example.org/${TOKEN}"}}}"#
    let file = ServerFile(target: .claude, path: ".mcp.json", text: source)
    #expect(throws: (any Error).self) { try MCPSync(home: home, file: file, name: "docs") }
    try seedServer()
    let text =
      "[mcp_servers.docs]\nurl = \"https://old.example.org\"\nbearer_token_env_var = \"API_TOKEN\"\n"
    try ContextShare.save(home: home, path: ".codex/config.toml", before: nil, text: text)
    #expect(
      try serverPlan().destinations.first { $0.id == ".codex/config.toml" }?.status == .unsupported)
  }
}

extension WorkspaceTests {
  @Test func directOpenCodeKeepsLayoutAndRestoresFromTrash() throws {
    let text =
      #"{"permission":"ask","mcp":{"docs":{"type":"remote","url":"https://example.org/docs"}}}"#
    try Data(text.utf8).write(to: path("opencode.json"))
    let source = try #require(ServerFile.discover(home).first { $0.id == "opencode.json" })
    #expect(!source.manual)
    #expect(source.entries["docs"] == "https://example.org/docs")
    let extra = try source.changing("second", to: syncURL)
    #expect(!extra.contains("\"servers\""))
    #expect(extra.contains("permission"))
    try lib.trashServer(source, name: "docs")
    let reopened = try Library(home: home)
    let item = try #require(try reopened.state().serverTrash?.first)
    #expect(try reopened.state().trashCount == 1)
    #expect(try ContextShare.read(home: home, path: source.id)?.contains("docs") == false)
    try reopened.manageServerTrash(item, restore: true)
    #expect(try ContextShare.read(home: home, path: source.id) == text)
    #expect(try reopened.state().trashCount == 0)
  }

  @Test func serverTrashProtectsNewerChangesAndStaleReviews() throws {
    let text = "[mcp_servers.docs]\nurl = \"https://example.org/docs\"\n"
    let file = ".codex/config.toml"
    try ContextShare.save(home: home, path: file, before: nil, text: text)
    let source = try #require(ServerFile.discover(home).first { $0.id == file })
    try lib.trashServer(source, name: "docs")
    #expect(throws: (any Error).self) { try lib.trashServer(source, name: "docs") }
    let item = try #require(try lib.state().serverTrash?.first)
    try Data("# recent".utf8).write(to: path(file))
    #expect(throws: (any Error).self) { try lib.manageServerTrash(item, restore: true) }
    #expect(throws: (any Error).self) { try lib.emptyTrash(expected: []) }
    try lib.emptyTrash(expected: [], servers: [item])
    #expect(try lib.state().trashCount == 0)
    #expect(try ContextShare.read(home: home, path: file) == "# recent")
  }
}
