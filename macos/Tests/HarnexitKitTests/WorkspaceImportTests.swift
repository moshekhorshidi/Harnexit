import Foundation
import Testing

@testable import HarnexitKit

@Suite struct WorkspaceImportTests {
  let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  var home: URL { parent.appendingPathComponent("workspace") }
  var source: URL { parent.appendingPathComponent("source") }
  let fm = FileManager.default
  func write(_ path: String, _ text: String) throws {
    let url = source.appendingPathComponent(path)
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
  }
  init() throws {
    try fm.createDirectory(at: home, withIntermediateDirectories: true)
  }
  let skill = "---\nname: demo\ndescription: Run checks\n---\nReview the changes."

  @Test func importSnapshotsOnlyReviewedItems() throws {
    defer { try? fm.removeItem(at: parent) }
    try write("skills/demo/SKILL.md", skill)
    try write("skills/demo/scripts/check.sh", "echo test")
    try write("AGENTS.md", "Review changes")
    try write(".claude/commands/test.md", "Test")
    try write(".claude/agents/dev.md", "Dev")
    try write(".cursor/rules/style.mdc", "Use spaces")
    try write(".claude/settings.json", "{}")
    try write(".mcp.json", "{}")
    let plan = try WorkspaceImport.scan(source, home: home)
    #expect(
      Set(plan.items.map(\.id)) == [
        "AGENTS.md", ".claude/commands/test.md", ".claude/agents/dev.md", ".cursor/rules/style.mdc",
        "skills/demo/SKILL.md",
      ])
    let entry = try #require(plan.items.first { $0.kind == nil })
    #expect(!entry.warnings.isEmpty)
    #expect(entry.preview("SKILL.md") == skill)
    #expect(try fm.contentsOfDirectory(atPath: home.path).isEmpty)
    try write("AGENTS.md", "Changed after review")
    try write("skills/demo/SKILL.md", "Changed after review")
    let result = plan.apply([entry.id, "AGENTS.md"])
    #expect(result.failures.isEmpty)
    #expect(result.skills == ["demo"])
    #expect(try ContextShare.read(home: home, path: "AGENTS.md") == "Review changes")
    #expect(try ContextShare.read(home: home, path: ".claude/commands/test.md") == nil)
    let library = try Library(home: home)
    #expect(try library.document(name: "demo").1 == skill)
    #expect(throws: HubError.self) {
      try library.preview(name: "demo", harness: .claude, deploy: true)
    }
    let install = try library.preview(
      name: "demo", harness: .claude, deploy: true, allowNewRoot: true)
    try library.apply(install, confirmOverlap: true)
    #expect(try ContextShare.read(home: home, path: ".claude/skills/demo/SKILL.md") == skill)
    #expect(plan.apply([entry.id, "AGENTS.md"]).failures.count == 2)
  }

  @Test func rejectUnsafeOrChangedInput() throws {
    defer { try? fm.removeItem(at: parent) }
    try write("skills/demo/SKILL.md", skill)
    try fm.createSymbolicLink(
      at: source.appendingPathComponent("skills/demo/out"), withDestinationURL: home)
    try write("AGENTS.md", "Incoming")
    let plan = try WorkspaceImport.scan(source, home: home)
    #expect(plan.items.map(\.id) == ["AGENTS.md"])
    #expect(!plan.issues.isEmpty)
    try Data("Keep me".utf8).write(to: home.appendingPathComponent("AGENTS.md"))
    #expect(plan.apply(["AGENTS.md"]).failures.count == 1)
    #expect(try ContextShare.read(home: home, path: "AGENTS.md") == "Keep me")
    let cancel = GitCancellation()
    cancel.cancel()
    #expect(throws: CancellationError.self) {
      try WorkspaceImport.scan(source, home: home, cancellation: cancel)
    }
  }

  @Test func createSkillAndRestrictRemoteSources() throws {
    defer { try? fm.removeItem(at: parent) }
    let plan = try WorkspaceImport.createSkill(
      name: "sample", summary: "Check: changes", body: "Check changes.", home: home)
    #expect(plan.items.first?.title == "sample")
    #expect(plan.apply(Set(plan.items.map(\.id))).skills == ["sample"])
    #expect(throws: HubError.self) {
      try WorkspaceImport.createSkill(name: "../escape", summary: "demo", body: "Test", home: home)
    }
    #expect(
      try WorkspaceImport.repository(" https://github.com/org/repo ")
        == "https://github.com/org/repo")
    for url in [
      "http://github.com/a/b", "https://github.com.evil.invalid/a/b",
      "https://github.com/u/r?token=x", "https://github.com/u/..", "file:///test",
    ] {
      #expect(throws: HubError.self) { try WorkspaceImport.repository(url) }
    }
  }
}
