import Foundation
import SkillInventory
import Testing

@testable import HarnexitKit

@Test func connectionReportRevealsControlCharacters() {
  var report = MCPConnectionReport(outcome: .connected, message: "Bad\u{1B}[2J")
  report.serverName = "Docs\u{1B}]0;x\u{7}"
  report.tools = ["one\u{202E}"]
  #expect(!report.lines.joined().unicodeScalars.contains { $0.value < 32 || $0.value == 0x202E })
}

extension WorkspaceTests {
  /// A stopped cleanup must not lock the library once the skills folder is gone.
  @Test func cleanupRecoversWithoutItsSkillsFolder() throws {
    try lib.apply(importPlan())
    let digest = try lib.state().assets[0].current
    let record = [
      "name": name, "stage": ".hub-" + UUID().uuidString, "new": digest, "harness": "Cursor",
      "physicalRoot": ".agents", "cleanupDigest": digest,
    ]
    let journal = path(".harnexit/pending.json")
    try JSONSerialization.data(withJSONObject: record).write(to: journal)
    #expect(!fm.fileExists(atPath: path(".agents").path))
    #expect(try lib.state().assets.count == 1)
    #expect(!fm.fileExists(atPath: journal.path))
  }
}

@Test func newFilesAreNeverReadAsPatches() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: root) }
  try Git(root: root).run(["init", "-q"])
  func write(_ name: String, _ text: String) throws {
    try Data(text.utf8).write(to: root.appendingPathComponent(name))
  }
  // Text before the first hunk of a patch is left out of the comparison.
  let disguised = "diff --git a b\nHidden instruction\n@@ -0,0 +1 @@\n+Harmless\n"
  try write("AGENTS.md", disguised)
  let change = try TeamRepo.diff(root, path: "AGENTS.md", incoming: false)
  #expect(!change.isPatch && change.text == disguised && !change.truncated)

  try write("CLAUDE.md", String(repeating: "é", count: 200_000))
  let long = try TeamRepo.diff(root, path: "CLAUDE.md", incoming: false)
  #expect(long.truncated && long.text.hasPrefix("é"))

  try write("private.txt", "Outside text")
  try fm.createSymbolicLink(
    at: root.appendingPathComponent("GEMINI.md"),
    withDestinationURL: root.appendingPathComponent("private.txt"))
  #expect(
    try !TeamRepo.diff(root, path: "GEMINI.md", incoming: false).text.contains("Outside"))
}
