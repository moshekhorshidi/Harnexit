import Foundation
import Testing

@testable import HarnexitKit

@Suite final class WorkspaceTests {
  var home: URL!
  var lib: Library!
  let name = "review"
  var first: String { "---\nname: review\ndescription: Review changes\n---\nFirst revision" }
  var revised: String { first + "\nUpdated" }
  func detachOriginal() throws {
    try fm.moveItem(at: path(".claude/skills/review"), to: path("saved-original"))
  }
  let fm = FileManager.default
  init() throws {
    home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let source = home.appendingPathComponent(".claude/skills/review/references")
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    try fm.createDirectory(
      at: home.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
    try Data(first.utf8).write(to: path(".claude/skills/review/SKILL.md"))
    try Data([0, 1, 2]).write(to: source.appendingPathComponent("guide.bin"))
    lib = try Library(home: home)
  }
  deinit { if let home { try? fm.removeItem(at: home) } }
  func path(_ rel: String) -> URL { home.appendingPathComponent(rel) }
  func importPlan() throws -> Plan { try lib.preview(name: name, harness: .claude, deploy: false) }
  func syncPlan() throws -> Plan { try lib.preview(name: name, harness: .cursor, deploy: true) }
  @Test(arguments: [".harnex", ".harness-hub"]) func rebrandOpensLegacyVaultInPlace(legacy: String)
    throws
  {
    try lib.apply(importPlan())
    let saved = try lib.state().assets[0]
    lib = nil
    try fm.moveItem(at: path(".harnexit"), to: path(legacy))
    let preview = try Library.reviewSync(home: home, name: name, harness: .cursor)
    #expect(preview.digest == saved.current)
    lib = try Library(home: home)
    #expect(try lib.state().assets.first?.id == saved.id)
    #expect(!fm.fileExists(atPath: path(".harnexit").path))
    try fm.createDirectory(at: path(".harnexit"), withIntermediateDirectories: false)
    #expect(throws: (any Error).self) { try Library(home: home) }
    #expect(fm.fileExists(atPath: path(legacy + "/library.json").path))
  }

  @Test func renameByEditingHeader() throws {
    try lib.apply(importPlan())
    try detachOriginal()
    try lib.apply(syncPlan())
    try fm.moveItem(at: path("saved-original"), to: path(".claude/skills/review"))
    let original = try lib.state().assets[0]
    try lib.saveProfile("QA", assets: [original.id])
    let target = "optimal-coder"
    let text = revised.replacingOccurrences(of: "name: review", with: "name: " + target)
    for bad in ["Optimal-Coder", "../escape", "two--words", "bad\\n"] {
      #expect(throws: (any Error).self) {
        try lib.edit(
          name: name, baseline: original.current,
          text: text.replacingOccurrences(of: target, with: "\"" + bad + "\""))
      }
    }
    try lib.edit(name: name, baseline: original.current, text: text)
    let state = try Library(home: home).state()
    #expect(state.assets.count == 1)
    let renamed = state.assets[0]
    #expect(renamed.name == target)
    #expect(renamed.id == original.id)
    #expect(state.profiles["QA"] == [original.id])
    #expect(try lib.document(name: target).1 == text)
    #expect(throws: (any Error).self) { try lib.document(name: name) }
    for root in [".claude", ".agents"] {
      #expect(!fm.fileExists(atPath: path(root + "/skills/review").path))
      #expect(
        try Data(contentsOf: path(root + "/skills/optimal-coder/references/guide.bin"))
          == Data([0, 1, 2]))
      #expect(
        try Data(contentsOf: path(root + "/skills/optimal-coder/SKILL.md"))
          == Data(first.replacingOccurrences(of: "review", with: target).utf8))
    }
    #expect(state.ownedCopies == [".agents/optimal-coder"])
    #expect(state.deployments.count == 2)

    try lib.restore(name: target, baseline: renamed.current, to: original.current)
    #expect(try lib.document(name: name).1 == first)
    #expect(!fm.fileExists(atPath: path(".agents/skills/optimal-coder").path))
    try lib.restore(name: name, baseline: original.current, to: renamed.current)
    #expect(try lib.document(name: target).1 == text)
    try lib.removeCopy(
      name: target, root: .shared, expected: #require(state.deployments[".agents/optimal-coder"]))
    #expect(!fm.fileExists(atPath: path(".agents/skills/optimal-coder").path))
  }

  @Test func renameStopsAtConflictOrEditedCopy() throws {
    try lib.apply(importPlan())
    try detachOriginal()
    try lib.apply(syncPlan())
    try fm.moveItem(at: path("saved-original"), to: path(".claude/skills/review"))
    let skill = try lib.state().assets[0]
    let conflict = path(".agents/skills/another")
    try fm.createDirectory(at: conflict, withIntermediateDirectories: false)
    #expect(throws: (any Error).self) { try lib.renameSkill(skill, to: "another") }
    try fm.removeItem(at: conflict)
    try Data(revised.utf8).write(to: path(".agents/skills/review/SKILL.md"))
    #expect(throws: (any Error).self) { try lib.renameSkill(skill, to: "another") }
    #expect(try lib.state().assets[0].name == name)
    #expect(try Data(contentsOf: path(".claude/skills/review/SKILL.md")) == Data(first.utf8))
    #expect(!fm.fileExists(atPath: path(".claude/skills/another").path))
  }

  @Test func recoverInterruptedFolderRename() throws {
    try lib.apply(importPlan())
    let asset = try lib.state().assets[0]
    let manifest = path(".harnexit/library.json")
    let before = try Data(contentsOf: manifest)
    try lib.renameSkill(asset, to: "another")
    let after = try lib.state().assets[0].current
    let token = UUID().uuidString
    let record: [String: Any] = [
      "id": asset.id.uuidString, "source": name, "target": "another",
      "moves": [["root": ".claude", "before": asset.current, "after": after, "token": token]],
    ]
    try before.write(to: manifest)
    try Data(first.utf8).write(to: path(".claude/.hub-" + token))
    try JSONSerialization.data(withJSONObject: record).write(to: path(".harnexit/rename.json"))
    #expect(try Library(home: home).state().assets[0].name == name)
    #expect(!fm.fileExists(atPath: path(".claude/skills/another").path))
    #expect(!fm.fileExists(atPath: path(".harnexit/rename.json").path))
    #expect(try Data(contentsOf: path(".claude/skills/review/SKILL.md")) == Data(first.utf8))
  }

  @Test func renamePreservesFormatting() throws {
    let doc =
      "---\r\ndescription: café 🐈\r\nmetadata:\r\n  name: nested\r\nname: 'review' # keep\r\n---\r\nreview"
    try Data(doc.utf8).write(to: path(".claude/skills/review/SKILL.md"))
    try lib.apply(importPlan())
    try lib.renameSkill(lib.state().assets[0], to: "another")
    let expected = doc.replacingOccurrences(of: "'review'", with: "another")
    #expect(try lib.document(name: "another").1 == expected)
    #expect(try Data(contentsOf: path(".claude/skills/another/SKILL.md")) == Data(expected.utf8))
  }

  @Test func archiveKeepsRevisions() throws {
    try Data([1]).write(to: path(".claude/skills/review/references/.DS_Store"))
    let preview = try importPlan()
    #expect(!preview.files.contains(where: { $0.hasSuffix(".DS_Store") }))
    try lib.apply(preview)
    try lib.edit(name: name, baseline: preview.digest, text: revised)
    let item = try lib.state().assets[0]
    try lib.saveProfile("QA", assets: [item.id])
    try lib.archive(item, archived: true)
    let reopened = try Library(home: home)
    #expect(try reopened.state().assets[0].archived == true)
    #expect(try reopened.previewDocument(item, digest: preview.digest) == first)
    try reopened.restore(name: name, baseline: item.current, to: preview.digest)
    #expect(try reopened.document(name: name).1 == first)
    #expect(try reopened.state().profiles["QA"] == [item.id])
    #expect(fm.fileExists(atPath: path(".claude/skills/review/SKILL.md").path))
  }
  @Test func mergeServers() throws {
    let original =
      #"{"keep":1,"mcpServers":{"one":{"url":"https://example.org","headers":{"token":"private"}},"two":{"command":"local"}}}"#
    let file = ServerFile(target: .claude, path: ".mcp.json", text: original)
    let updated = try file.changing("one", to: "https://example.org/new")
    #expect(updated.contains("private") && updated.contains("keep") && updated.contains("local"))
    let removed = try ServerFile(target: .claude, path: file.id, text: updated).changing(
      "one", to: nil)
    #expect(!removed.contains("private") && removed.contains("local"))
    #expect(throws: (any Error).self) {
      try ServerFile(target: .claude, path: file.id, text: "{").changing("one", to: nil)
    }
  }
  @Test func testFullWorkflow() throws {
    let plan = try importPlan()
    #expect(Set(plan.files) == ["SKILL.md", "references/guide.bin"])
    #expect(try lib.state().assets.isEmpty)
    try lib.apply(plan)
    try detachOriginal()
    try lib.apply(syncPlan())
    let old = try lib.document(name: name)
    try lib.edit(name: name, baseline: old.0, text: revised)
    try lib.apply(syncPlan())
    #expect(try String(contentsOf: path(".agents/skills/review/SKILL.md")) == revised)
    #expect(
      try Data(contentsOf: path(".agents/skills/review/references/guide.bin")) == Data([0, 1, 2]))
    #expect(try String(contentsOf: path("saved-original/SKILL.md")) == first)
    let current = try lib.state().assets[0]
    try lib.restore(name: name, baseline: current.current, to: old.0)
    try lib.apply(syncPlan())
    try lib.apply(syncPlan())
    #expect(try lib.document(name: name).1 == first)
    #expect(try lib.state().assets[0].revisions.count == 2)
    #expect(try Library(home: home).state().assets[0].id == current.id)
  }
  @Test func testExportAndRestore() throws {
    try lib.apply(importPlan())
    let asset = try lib.state().assets[0]
    try lib.saveProfile("Review", assets: [asset.id])
    let exported = try lib.backup(to: home)
    let other = path("clean")
    try fm.createDirectory(at: other, withIntermediateDirectories: false)
    let restored = try Library(home: other)
    try restored.restoreBackup(from: path(exported))
    let state = try restored.state()
    #expect(state.assets[0].id == asset.id)
    #expect(state.profiles["Review"] == [asset.id])
    #expect(state.deployments.isEmpty)
    #expect(try restored.document(name: name).1 == first)
    #expect(throws: (any Error).self) { try restored.restoreBackup(from: path(exported)) }
  }
  @Test func testStaleImportAndEdit() throws {
    let plan = try importPlan()
    try Data(revised.utf8).write(to: path(".claude/skills/review/SKILL.md"))
    #expect(throws: (any Error).self) { try lib.apply(plan) }
    try lib.apply(importPlan())
    #expect(throws: (any Error).self) {
      try lib.edit(name: name, baseline: plan.digest, text: "old editor")
    }
  }
  @Test func testIndependentDestinationChanges() throws {
    try lib.apply(importPlan())
    try detachOriginal()
    try lib.apply(syncPlan())
    let preview = try syncPlan()
    try Data("User edit".utf8).write(to: path(".agents/skills/review/SKILL.md"))
    #expect(throws: (any Error).self) { try lib.apply(preview) }
    #expect(throws: (any Error).self) { try syncPlan() }
    #expect(try String(contentsOf: path(".agents/skills/review/SKILL.md")) == "User edit")
  }
  @Test func testLinksAndNames() throws {
    try fm.createSymbolicLink(at: path(".claude/skills/review/link"), withDestinationURL: home)
    #expect(throws: (any Error).self) { try importPlan() }
    #expect(throws: (any Error).self) {
      try lib.preview(name: "..", harness: .cursor, deploy: false)
    }
  }
  @Test func testProfileAndCorruptRevision() throws {
    try lib.apply(importPlan())
    let asset = try lib.state().assets[0]
    try lib.saveProfile("Work", assets: [asset.id])
    #expect(try lib.state().profiles["Work"] == [asset.id])
    #expect(throws: (any Error).self) { try lib.saveProfile("Missing", assets: [UUID()]) }
    try detachOriginal()
    try Data("Bad copy".utf8).write(to: path(".harnexit/revisions/\(asset.current)/SKILL.md"))
    #expect(throws: (any Error).self) { try syncPlan() }
  }
  @Test func testUnfinishedJournal() throws {
    let plan = try importPlan()
    try lib.apply(plan)
    let stage = ".hub-" + UUID().uuidString
    try fm.createDirectory(at: path(".cursor/skills"), withIntermediateDirectories: true)
    try fm.copyItem(at: path(".claude/skills/review"), to: path(".cursor/skills/" + stage))
    let record = ["name": name, "stage": stage, "new": plan.digest, "harness": "Cursor"]
    let journal = path(".harnexit/pending.json")
    try JSONSerialization.data(withJSONObject: record).write(to: journal)
    _ = try lib.state()
    #expect(!fm.fileExists(atPath: journal.path))
    #expect(!fm.fileExists(atPath: path(".cursor/skills/" + stage).path))
    try fm.copyItem(at: path(".claude/skills/review"), to: path(".cursor/skills/review"))
    try JSONSerialization.data(withJSONObject: record).write(to: journal)
    #expect(try lib.state().deployments[".cursor/review"] == plan.digest)
    #expect(!fm.fileExists(atPath: journal.path))
  }
  @Test func visibilityAndUnmanagedLinks() throws {
    try fm.createSymbolicLink(at: path(".claude/skills/linked"), withDestinationURL: home)
    let rows = try discover(home: home)
    let cursor = try #require(rows.first { $0.harness == .cursor })
    #expect(cursor.skills.contains { $0.linked && $0.name == "linked" })
    try lib.apply(importPlan())
    let visible = try syncPlan()
    #expect(visible.notice != nil)
    try lib.apply(visible)
    #expect(!fm.fileExists(atPath: path(".cursor/skills/review").path))
    #expect(!fm.fileExists(atPath: path(".agents/skills/review").path))
    let plan = try lib.preview(name: name, harness: .codex, deploy: true)
    #expect(plan.overlapWarning?.contains("Cursor") == true)
    #expect(plan.overlapWarning?.contains("OpenCode") == true)
    #expect(throws: (any Error).self) { try lib.apply(plan) }
    #expect(!fm.fileExists(atPath: path(".agents/skills/review").path))
    try lib.apply(plan, confirmOverlap: true)
    #expect(try String(contentsOf: path(".agents/skills/review/SKILL.md")) == first)
    let repeated = try lib.preview(name: name, harness: .codex, deploy: true)
    #expect(repeated.changes.isEmpty)
    try Data(revised.utf8).write(to: path(".agents/skills/review/SKILL.md"))
    #expect(throws: (any Error).self) { try lib.apply(repeated, confirmOverlap: true) }
    #expect(throws: (any Error).self) { try lib.preview(name: name, harness: .codex, deploy: true) }
  }

  @Test func syncCodexIntoClaudeRequiresCurrentConfirmation() throws {
    try fm.createDirectory(at: path(".agents/skills"), withIntermediateDirectories: true)
    try fm.moveItem(at: path(".claude/skills/review"), to: path(".agents/skills/review"))
    try lib.apply(lib.preview(name: name, harness: .codex, deploy: false))
    let preview = try lib.preview(name: name, harness: .claude, deploy: true)
    #expect(preview.overlapWarning != nil)
    #expect(throws: (any Error).self) { try lib.apply(preview) }
    try fm.moveItem(at: path(".agents/skills/review"), to: path("aside"))
    #expect(throws: (any Error).self) { try lib.apply(preview, confirmOverlap: true) }
    try fm.moveItem(at: path("aside"), to: path(".agents/skills/review"))
    try lib.apply(lib.preview(name: name, harness: .claude, deploy: true), confirmOverlap: true)
    #expect(try String(contentsOf: path(".claude/skills/review/SKILL.md")) == first)
    #expect(try String(contentsOf: path(".agents/skills/review/SKILL.md")) == first)
  }

  @Test func inventoryContinuesAfterUnreadableFolder() throws {
    let blocked = path(".cursor/skills/private-notes")
    try fm.createDirectory(at: blocked, withIntermediateDirectories: true)
    let sibling = path(".cursor/skills/design")
    try fm.createDirectory(at: sibling, withIntermediateDirectories: true)
    try Data().write(to: sibling.appendingPathComponent("SKILL.md"))
    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: blocked.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: blocked.path) }
    let rows = try discover(home: home)
    let cursor = try #require(rows.first { $0.harness == .cursor })
    #expect(cursor.issues.map(\.path) == [".cursor/skills/private-notes"])
    #expect(Set(cursor.skills.map(\.name)) == ["design", "review"])
    #expect(rows.first { $0.harness == .claude }?.issues.isEmpty == true)
    try lib.apply(importPlan())
    #expect(throws: (any Error).self) { try lib.preview(name: name, harness: .codex, deploy: true) }
  }

  @Test func oversizedRootStillReturnsOtherInstallationsAndPartialResults() throws {
    let dir = path(".cursor/skills")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    for index in 0...8192 {
      try fm.createSymbolicLink(
        at: dir.appendingPathComponent("item-\(index)"), withDestinationURL: home)
    }
    let rows = try discover(home: home)
    let cursor = try #require(rows.first { $0.harness == .cursor })
    #expect(cursor.issues.map(\.path) == [".cursor/skills"])
    #expect(cursor.skills.filter(\.linked).count == 8192)
    #expect(rows.first { $0.harness == .claude }?.skills.first?.name == name)
  }
  @Test func visibilityChangesAfterPreview() throws {
    try lib.apply(importPlan())
    try detachOriginal()
    let preview = try syncPlan()
    try fm.createDirectory(at: path(".cursor/skills"), withIntermediateDirectories: true)
    try fm.copyItem(at: path("saved-original"), to: path(".cursor/skills/review"))
    #expect(throws: (any Error).self) { try lib.apply(preview) }
    #expect(!fm.fileExists(atPath: path(".agents/skills/review").path))
  }
  @Test func invalidManifestAndTextReview() throws {
    let plan = try importPlan()
    #expect(plan.textChanges["SKILL.md"] == first)
    try lib.apply(plan)
    #expect(throws: (any Error).self) {
      try lib.edit(name: name, baseline: plan.digest, text: "No metadata")
    }
    let wrong = first.replacingOccurrences(of: "name: review", with: "name: other")
    try Data(wrong.utf8).write(to: path(".claude/skills/review/SKILL.md"))
    #expect(throws: (any Error).self) { try importPlan() }
  }
  @Test func conflictingRecoveryPreservesJournal() throws {
    let plan = try importPlan()
    let record = [
      "name": name, "stage": ".hub-" + UUID().uuidString, "old": plan.digest, "new": plan.digest,
      "harness": "Cursor",
    ]
    try fm.createDirectory(at: path(".cursor/skills"), withIntermediateDirectories: true)
    let journal = path(".harnexit/pending.json")
    try JSONSerialization.data(withJSONObject: record).write(to: journal)
    #expect(throws: (any Error).self) { try lib.state() }
    #expect(fm.fileExists(atPath: journal.path))
  }
  @Test func changedInstallationCannotBeUninstalled() throws {
    try lib.apply(importPlan())
    try detachOriginal()
    try lib.apply(syncPlan())
    let digest = try lib.state().assets[0].current
    let destination = path(".agents/skills/review/SKILL.md")
    try Data(revised.utf8).write(to: destination)
    #expect(throws: (any Error).self) {
      try lib.removeCopy(name: name, root: .shared, expected: digest)
    }
    #expect(try String(contentsOf: destination) == revised)
  }
  @Test func competingWriterIsRejected() throws {
    let fd = open(path(".harnexit/lock").path, O_RDWR)
    #expect(fd >= 0)
    defer { close(fd) }
    #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)
    #expect(throws: (any Error).self) { try lib.state() }
  }
  @Test func managedRemovalAndPruning() throws {
    try lib.apply(importPlan())
    try detachOriginal()
    try lib.apply(syncPlan())
    let item = try lib.state().assets[0]
    try lib.edit(name: name, baseline: item.current, text: revised)
    try lib.apply(syncPlan())
    let current = try lib.state().assets[0]
    try lib.prune(current)
    #expect(try lib.state().assets[0].revisions.contains(current.current))
    try lib.removeCopy(name: name, root: .shared, expected: current.current)
    #expect(!fm.fileExists(atPath: path(".agents/skills/review").path))
    #expect(try lib.document(name: name).1 == revised)
    try lib.saveProfile("Demo", assets: [current.id])
    try lib.deleteProfile("Demo", expected: [current.id])
    try lib.moveToTrash(lib.state().assets[0])
    #expect(try lib.state().assets.isEmpty)
    try lib.deleteFromTrash(current.id)
    #expect(try lib.state().trash == nil)
    #expect(try revisionFolders().isEmpty)
    #expect(fm.fileExists(atPath: path("saved-original/SKILL.md").path))
  }

  func revisionFolders() throws -> [String] {
    try fm.contentsOfDirectory(atPath: path(".harnexit/revisions").path)
  }

  @Test func trashRestoresHistoryProfilesAndInstallRecords() throws {
    try lib.apply(importPlan())
    try detachOriginal()
    try lib.apply(syncPlan())
    let original = try lib.state().assets[0]
    try lib.edit(name: name, baseline: original.current, text: revised)
    let item = try lib.state().assets[0]
    try lib.saveProfile("Solo", assets: [item.id])
    let before = try lib.state()
    let installed = ".agents/" + name
    #expect(before.ownedCopies?.contains(installed) == true)

    try lib.moveToTrash(item)
    var state = try lib.state()
    #expect(state.assets.isEmpty)
    #expect(state.profiles.isEmpty)
    #expect(state.deployments.isEmpty)
    #expect(state.trash?.map(\.id) == [item.id])
    #expect(state.trash?.first?.profiles == ["Solo"])
    #expect(fm.fileExists(atPath: path(".agents/skills/review/SKILL.md").path))
    #expect(try revisionFolders().count == 2)

    try lib.restoreFromTrash(item.id)
    state = try lib.state()
    #expect(state.trash == nil)
    #expect(state.assets.first?.revisions == item.revisions)
    #expect(state.profiles["Solo"] == [item.id])
    #expect(state.deployments == before.deployments)
    #expect(state.ownedCopies == before.ownedCopies)
    #expect(try lib.document(name: name).1 == revised)
    try lib.removeCopy(name: name, root: .shared, expected: original.current)
    #expect(throws: (any Error).self) { try lib.restoreFromTrash(item.id) }
  }

  @Test func trashRestoreRefusesNameClashAndSurvivesBackupRestore() throws {
    try lib.apply(importPlan())
    let original = try lib.state().assets[0]
    try lib.moveToTrash(original)
    try Data(revised.utf8).write(to: path(".claude/skills/review/SKILL.md"))
    try lib.apply(importPlan())
    #expect(throws: (any Error).self) { try lib.restoreFromTrash(original.id) }
    #expect(try lib.state().trash?.count == 1)

    let exported = try lib.backup(to: home)
    let backup = try Data(contentsOf: path(exported + "/library.json"))
    #expect(try JSONDecoder().decode(LibraryState.self, from: backup).trash == nil)

    let replacement = try lib.state().assets[0]
    try lib.moveToTrash(replacement)
    #expect(throws: (any Error).self) { try lib.emptyTrash(expected: [original.id]) }
    try lib.restoreFromTrash(original.id)
    #expect(try lib.document(name: name).1 == first)
    try lib.emptyTrash(expected: [replacement.id])
    #expect(try lib.state().trash == nil)
    #expect(try revisionFolders().count == 1)
  }

  @Test func pruneListsWhatItDeletesAndSkipsDamagedLeftovers() throws {
    try lib.apply(importPlan())
    let original = try lib.state().assets[0]
    try lib.edit(name: name, baseline: original.current, text: revised)
    try lib.edit(name: name, baseline: lib.state().assets[0].current, text: revised + "\nThird")
    let item = try lib.state().assets[0]
    let state = try lib.state()
    // The imported revision is still the baseline of .claude/skills/review.
    #expect(state.prunableRevisions(of: item) == [item.revisions[1]])

    let damaged = path(".harnexit/revisions/" + item.revisions[1] + "/SKILL.md")
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: damaged.path)
    try Data("tampered".utf8).write(to: damaged)
    try fm.createDirectory(
      at: path(".harnexit/revisions/.gc-" + UUID().uuidString + "/nested"),
      withIntermediateDirectories: true)
    try lib.prune(item)
    #expect(try lib.state().assets[0].revisions == [item.revisions[0], item.revisions[2]])
    #expect(try Set(revisionFolders()) == [item.revisions[0], item.revisions[2]])
    #expect(try lib.state().prunableRevisions(of: lib.state().assets[0]).isEmpty)
  }
  @Test func nestedAdapterAndLegacyRecord() throws {
    let bytes = Data(#"{"id":"opencode","name":"OpenCode","base":".config/opencode"}"#.utf8)
    #expect(try JSONDecoder().decode(Harness.self, from: bytes) == .opencode)
    try lib.apply(importPlan())
    try detachOriginal()
    try fm.createDirectory(at: path(".config/opencode"), withIntermediateDirectories: true)
    try lib.apply(lib.preview(name: name, harness: .opencode, deploy: true))
    #expect(fm.fileExists(atPath: path(".config/opencode/skills/review/SKILL.md").path))
  }
  @Test func testMCPConfigurationIsExclusiveAndOffline() throws {
    for harness in MCPTarget.allCases {
      let config = try MCPConfig(target: harness, name: "docs", endpoint: "https://example.org/mcp")
      if fm.fileExists(atPath: path(config.relativePath).path) {
        #expect(try String(contentsOf: path(config.relativePath)) == config.text)
        continue
      }
      try config.create(in: home)
      #expect(try String(contentsOf: path(config.relativePath)) == config.text)
      #expect(throws: (any Error).self) { try config.create(in: home) }
    }
    #expect(throws: (any Error).self) {
      try MCPConfig(target: .cursor, name: "docs", endpoint: "https://u:p@example.org")
    }
    #expect(throws: (any Error).self) {
      try MCPConfig(target: .codex, name: "docs", endpoint: "https://example.org/?token=value")
    }
  }
}

extension WorkspaceTests {
  @Test func repositoryAndHomeSkillRoots() throws {
    for (harness, personal, _) in [
      (Harness.pi, SkillRoot.piHome, SkillRoot.pi), (.copilot, .copilotHome, .copilot),
      (.opencode, .opencode, .opencodeProject),
    ] {
      try fm.createDirectory(
        at: path(personal.rawValue + "/skills"), withIntermediateDirectories: true)
      let personalRows = try discover(home: home)
      #expect(personalRows.first { $0.harness == harness }?.roots.first == personal)
    }
    try fm.createDirectory(at: path(".git"), withIntermediateDirectories: true)
    try lib.apply(importPlan())
    try detachOriginal()
    for (harness, project) in [
      (Harness.pi, SkillRoot.pi), (.copilot, .copilot), (.opencode, .opencodeProject),
    ] {
      try fm.createDirectory(at: path(project.rawValue), withIntermediateDirectories: true)
      let plan = try lib.preview(name: name, harness: harness, deploy: true)
      #expect(plan.root == project)
      try lib.apply(plan)
      let rows = try discover(home: home)
      #expect(rows.first { $0.harness == harness }?.skills.first?.root == project)
      #expect(try lib.preview(name: name, harness: harness, deploy: false).digest == plan.digest)
    }
  }
}

@Test func serverFormatRoundTrip() throws {
  for target in MCPTarget.allCases {
    let config = try MCPConfig(target: target, name: "docs", endpoint: "https://example.org/one")
    let file = ServerFile(target: target, path: target.configurationPath, text: config.text)
    #expect(file.entries["docs"] == "https://example.org/one")
    let added = try file.changing("extra", to: "https://example.org/two")
    let modified = try ServerFile(target: target, path: file.id, text: added).changing(
      "docs", to: "https://example.org/changed")
    let removed = try ServerFile(target: target, path: file.id, text: modified).changing(
      "extra", to: nil)
    #expect(
      ServerFile(target: target, path: file.id, text: removed).entries == [
        "docs": "https://example.org/changed"
      ])
  }
  let jsonc = "{// preserve\n\"mcp\":{\"servers\":{}}}"
  let file = ServerFile(target: .opencode, path: "opencode.jsonc", text: jsonc)
  #expect(throws: (any Error).self) { try file.changing("docs", to: "https://example.org") }
}

extension WorkspaceTests {
  @Test func exportVerificationDetectsModifiedContentWithoutRestoring() throws {
    try lib.apply(importPlan())
    let asset = try #require(lib.state().assets.first)
    let backup = path(try lib.backup(to: home))
    #expect(try Library.verifyBackup(at: backup) == 1)
    try Data("changed".utf8).write(
      to: backup.appendingPathComponent("revisions/" + asset.current + "/SKILL.md"))
    #expect(throws: (any Error).self) { try Library.verifyBackup(at: backup) }
    #expect(try lib.state().assets.first?.current == asset.current)
  }
}
