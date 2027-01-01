import Foundation
import HarnexitKit
import Testing

@testable import HarnexitApp

private func health(_ url: URL) throws -> WorkspaceDoctor {
  let rows = try discover(home: url)
  return try WorkspaceDoctor.scan(
    home: url, installations: rows, context: discoverContext(home: url, installations: rows))
}

@Test func repairCopiesDoNotTouchWorkspaceUntilApproval() throws {
  let home = try Model.createDemo()
  defer { try? FileManager.default.removeItem(at: home) }
  let report = try health(home)
  let session = try RepairSession(home: home, report: report, selected: Set(report.repairPaths))
  defer { try? session.discard() }
  #expect(!session.folder.path.hasPrefix(home.path))
  #expect(session.files.count == 2)
  #expect(!session.prompt.contains(home.path))
  #expect(!session.prompt.contains(".claude/"))
  let file = session.files[0]
  let second = session.files[1]
  let copy = session.folder.appendingPathComponent(file.copy)
  let original = home.appendingPathComponent(file.id)
  #expect(file.copy.hasSuffix(".txt"))
  #expect(throws: (any Error).self) { try session.review(file.id) }
  let proposed = file.original + "\nCheck the changelog."
  try Data(proposed.utf8).write(to: copy)
  let review = try session.review(file.id)
  #expect(review.diff.contains("+Check the changelog."))
  #expect(try String(contentsOf: original, encoding: .utf8) == file.original)
  #expect(try ContextShare.backupFolder(home: home) == nil)
  let receipt = try session.apply(review)
  #expect(try String(contentsOf: original, encoding: .utf8) == proposed)
  #expect(
    try String(contentsOf: home.appendingPathComponent(receipt.backup), encoding: .utf8)
      == file.original)
  #expect(try ContextShare.read(home: home, path: second.id) == second.original)
  try session.undo(receipt)
  #expect(try String(contentsOf: original, encoding: .utf8) == file.original)
  try session.discard()
  let backups = try #require(try ContextShare.backupFolder(home: home))
  let saved = home.appendingPathComponent(receipt.backup)
  #expect(backups.path == saved.deletingLastPathComponent().path)
  #expect(try String(contentsOf: saved, encoding: .utf8) == file.original)
  #expect(!FileManager.default.fileExists(atPath: session.folder.path))
}

@Test func repairRefusesChangedFilesAndLinks() throws {
  let home = try Model.createDemo()
  defer { try? FileManager.default.removeItem(at: home) }
  let report = try health(home)
  let path = try #require(report.repairPaths.first)
  let session = try RepairSession(home: home, report: report, selected: [path])
  defer { try? session.discard() }
  let copy = session.folder.appendingPathComponent(session.files[0].copy)
  let source = home.appendingPathComponent(path)
  try Data("Suggested".utf8).write(to: copy)
  let review = try session.review(path)
  try Data("Changed".utf8).write(to: copy)
  #expect(throws: (any Error).self) { try session.apply(review) }
  try FileManager.default.removeItem(at: copy)
  try FileManager.default.createSymbolicLink(at: copy, withDestinationURL: source)
  #expect(throws: (any Error).self) { try session.review(path) }
  #expect(throws: (any Error).self) { try session.review("../AGENTS.md") }
  let pasted = try session.review(path, pasted: "Replacement")
  try Data("New work".utf8).write(to: source)
  #expect(throws: (any Error).self) { try session.apply(pasted) }
  #expect(try String(contentsOf: source, encoding: .utf8) == "New work")
}

@Test func repairRedactionAndValidation() throws {
  let home = try Model.createDemo()
  defer { try? FileManager.default.removeItem(at: home) }
  let token = UUID().uuidString
  let secret = "password = \"" + token + "\""
  try Data(secret.utf8).write(to: home.appendingPathComponent("AGENTS.md"))
  let path = ".mcp.json"
  try Data("{".utf8).write(to: home.appendingPathComponent(path))
  let report = try health(home)
  #expect(!report.repairPaths.contains("AGENTS.md"))
  #expect(throws: (any Error).self) {
    try RepairSession(home: home, report: report, selected: ["AGENTS.md"])
  }
  let json = try report.repairReport(json: true)
  let notes = try JSONDecoder().decode([WorkspaceDoctor.RepairNote].self, from: Data(json.utf8))
  #expect(notes.count == report.findings.count)
  #expect(!json.contains(token))
  #expect(try !report.repairReport().contains(token))
  let session = try RepairSession(home: home, report: report, selected: [path])
  defer { try? session.discard() }
  #expect(throws: (any Error).self) { try session.review(path, pasted: "{broken") }
  #expect(throws: (any Error).self) { try session.review(path, pasted: secret) }
  let receipt = try session.apply(session.review(path, pasted: "{}"))
  #expect(try !health(home).findings.contains { $0.path == path && $0.category == .invalid })
  try session.undo(receipt)
  #expect(try ContextShare.read(home: home, path: path) == "{")
  let second = try session.apply(session.review(path, pasted: "{}"))
  try Data("changed".utf8).write(to: home.appendingPathComponent(path))
  #expect(throws: (any Error).self) { try session.undo(second) }
}

func largeRepairDemo() throws -> URL {
  let home = try Model.createDemo()
  for index in 1...213 {
    for root in [".agents", ".claude"] {
      let folder = home.appendingPathComponent("\(root)/skills/check-\(index)")
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try Data("---\nname: check-\(index)\ndescription: Check changes\n---\nExample".utf8)
        .write(to: folder.appendingPathComponent("SKILL.md"))
    }
  }
  return home
}

@Test func repairSelectsAllAcrossLargeScans() throws {
  let home = try largeRepairDemo()
  defer { try? FileManager.default.removeItem(at: home) }
  let report = try health(home)
  let all = RepairMatches(report, query: "", category: nil)
  #expect(all.paths.count == 428)
  let filtered = RepairMatches(report, query: ".CLAUDE/", category: .duplicate)
  #expect(filtered.paths.count == 214)
  #expect(filtered.paths.allSatisfy { $0.hasPrefix(".claude/") })
  let json = try report.repairReport(json: true, including: filtered.findings)
  let notes = try JSONDecoder().decode([WorkspaceDoctor.RepairNote].self, from: Data(json.utf8))
  #expect(report.repairNotes(including: filtered.findings).map(\.file) == notes.map(\.file))
  #expect(Set(notes.map(\.file)) == Set(filtered.paths))
  #expect(try report.repairReport().contains("428 findings"))
  #expect(RepairMatches(report, query: "no-match", category: nil).paths.isEmpty)
  let session = try RepairSession(home: home, report: report, selected: Set(all.paths))
  defer { try? session.discard() }
  #expect(session.files.count == 428)
  #expect(session.prompt.contains("428 findings"))
  #expect(!session.prompt.contains(".claude/"))
  try session.discard()
  #expect(!FileManager.default.fileExists(atPath: session.folder.path))
}

@Test func repairFilterCannotExposeExcludedDuplicates() throws {
  let home = try Model.createDemo()
  defer { try? FileManager.default.removeItem(at: home) }
  try Data("password = \"\(UUID().uuidString)\"".utf8).write(
    to: home.appendingPathComponent(".agents/skills/review/SKILL.md"))
  try Data(repeating: 65, count: 256 * 1024 + 1).write(
    to: home.appendingPathComponent(".claude/skills/review/SKILL.md"))
  let report = try health(home)
  let matches = RepairMatches(report, query: "review", category: .duplicate)
  #expect(matches.findings.count == 2)
  #expect(matches.paths.isEmpty)
  #expect(try report.repairReport(including: matches.findings).contains("2 findings"))
}
