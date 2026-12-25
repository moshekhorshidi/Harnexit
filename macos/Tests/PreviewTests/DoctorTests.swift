import Foundation
import HarnexitKit
import Testing

@testable import HarnexitApp

private func scan(_ root: URL) throws -> WorkspaceDoctor {
  let rows = try discover(home: root)
  return try WorkspaceDoctor.scan(
    home: root, installations: rows, context: discoverContext(home: root, installations: rows))
}

@Test func demoIsIndependentAndDiagnosticsExcludeContent() throws {
  let root = try Model.createDemo()
  defer { try? FileManager.default.removeItem(at: root) }
  let original = try scan(root)
  #expect(original.skills == 2)
  #expect(original.findings.filter { $0.category == .duplicate }.count == 2)
  #expect(original.servers == 1)
  let doc = root.appendingPathComponent("AGENTS.md")
  let value = UUID().uuidString
  let text = "password = \"" + value + "\"\n[missing](absent.md)\n[ignored](https://example.org)"
  try Data(text.utf8).write(to: doc)
  try Data("Override".utf8).write(to: root.appendingPathComponent("AGENTS.override.md"))
  try Data("{".utf8).write(to: root.appendingPathComponent(".mcp.json"))
  let report = try scan(root)
  let kinds = Set(report.findings.map(\.category))
  #expect(kinds.isSuperset(of: [.credentials, .missing, .override, .invalid, .duplicate]))
  #expect(!report.summary.contains(root.path))
  #expect(!report.summary.contains("absent.md"))
  #expect(!report.summary.contains(value))
  #expect(!report.summary.contains("AGENTS.md"))
  #expect(try Data(contentsOf: doc) == Data(text.utf8))
  #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(".harnexit").path))
}

@Test func sharedSkillIsCountedOnceAndLinkedFilesAreSkipped() throws {
  let root = try Model.createDemo()
  defer { try? FileManager.default.removeItem(at: root) }
  try FileManager.default.removeItem(at: root.appendingPathComponent(".claude"))
  let link = root.appendingPathComponent("CLAUDE.md")
  try FileManager.default.createSymbolicLink(
    at: link, withDestinationURL: root.appendingPathComponent("AGENTS.md"))
  let report = try scan(root)
  #expect(report.skills == 1)
  #expect(!report.findings.contains { $0.category == .duplicate })
  #expect(report.findings.contains { $0.category == .skipped && $0.path == "CLAUDE.md" })
}

@Test @MainActor func droppedSkillRequiresReview() async throws {
  let root = try Model.createDemo()
  defer { try? FileManager.default.removeItem(at: root) }
  let model = Model()
  model.home = root
  model.installations = try discover(home: root)
  #expect(!model.handleDrop([]))
  #expect(model.handleDrop([root.appendingPathComponent(".claude/skills/review/SKILL.md")]))
  let deadline = ContinuousClock.now + .seconds(5)
  while model.busy && ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(model.review?.plans.count == 1)
  #expect(try Library(home: root).state().assets.isEmpty)
}
