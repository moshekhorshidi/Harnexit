import HarnexitKit
import SwiftUI
import Testing

@testable import HarnexitApp

@Test @MainActor func editorSizeFitsDisplay() {
  let screen = CGSize(width: 1280, height: 800)
  let compact = PanelSize.narrow.fitted(scale: 1, screen: screen)
  let wide = PanelSize.large.fitted(scale: 1, screen: screen)
  #expect(PanelSize.medium.fitted(scale: 1, screen: screen) == CGSize(width: 850, height: 620))
  #expect(wide.width > compact.width)
  #expect(wide.height > compact.height)
  let large = PanelSize.large.fitted(scale: 1.6, screen: screen)
  #expect(large.width < screen.width)
  #expect(large.height < screen.height)
}

@Test func creationUsesToolPaths() {
  let paths = ContextShare.destinations(kind: .subagents, name: "review", userScope: false).map(
    \.path)
  #expect(paths.contains(".codex/agents/review.toml"))
  #expect(paths.contains(".claude/agents/review.md"))
  #expect(ContextShare.destinations(kind: .commands, name: "../escape", userScope: false).isEmpty)
  #expect(ContextShare.destinations(kind: .hooks, name: "test", userScope: true).isEmpty)
}

@MainActor private func waitForSave(_ model: Model) async throws {
  let deadline = ContinuousClock.now + .seconds(5)
  while model.busy && ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(10))
  }
  try #require(!model.busy)
}

@Test @MainActor func creationRefusesOverwriteAndRetainsFailedDraft() async throws {
  let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: home) }
  let model = Model()
  model.home = home
  let path = "AGENTS.md"
  model.editFile(path, creating: true)
  try await waitForSave(model)
  let draft = try #require(model.fileEditor)
  #expect(draft.before == nil)
  let url = home.appendingPathComponent(path)
  try Data("external".utf8).write(to: url)
  model.saveFile(draft, text: "mine")
  try await waitForSave(model)
  #expect(model.fileProblem != nil)
  #expect(model.fileEditor?.id == draft.id)
  #expect(try String(contentsOf: url) == "external")
  model.fileEditor = nil
  model.editFile(path, creating: true)
  try await waitForSave(model)
  #expect(model.fileEditor == nil)
  #expect(model.error != nil)
}

@Test @MainActor func failedProjectSaveKeepsEditorOpen() async throws {
  let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: home) }
  let model = Model()
  model.home = home
  var closed = false
  model.saveProject("Example", [UUID()], expected: nil) { closed = true }
  try await waitForSave(model)
  #expect(!closed)
  #expect(model.fileProblem != nil)
}

@Test func inventoryCountsDistinctFilesAcrossReaders() throws {
  let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: home) }
  for root in [".agents", ".pi", ".github"] {
    let dir = home.appendingPathComponent(root + "/skills/example")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data().write(to: dir.appendingPathComponent("SKILL.md"))
  }
  try FileManager.default.createSymbolicLink(
    atPath: home.appendingPathComponent(".pi/skills/link").path, withDestinationPath: "example")
  let rows = try discover(home: home)
  var filter = SkillInventoryFilter()
  let all = filter.apply(to: rows)
  #expect(all.total == 3 && all.shared == 1)
  #expect(!all.groups.contains { $0.id == .gemini || $0.id == .antigravityIDE })
  filter.harness = .pi
  #expect(filter.apply(to: rows).matching == 2)
  filter.sharedOnly = true
  #expect(filter.apply(to: rows).matching == 1)
  filter.query = ".pi/"
  #expect(filter.apply(to: rows).groups.isEmpty)
  filter.sharedOnly = false
  #expect(filter.apply(to: rows).matching == 1)
}

@Test func searchRestoresExpansion() {
  var expansion = HarnessExpansion()
  #expect(expansion.collapsed == Set(Harness.allCases))
  expansion.collapsed.remove(.claude)
  expansion.search("rev")
  #expect(expansion.collapsed.isEmpty)
  expansion.search("review")
  expansion.search("")
  #expect(expansion.collapsed == Set(Harness.allCases).subtracting([.claude]))
}

@Test @MainActor func explicitProjectDestination() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let folder = root.appendingPathComponent(".claude/skills/review")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  try Data("---\nname: review\ndescription: Review changes\n---\nCheck.".utf8).write(
    to: folder.appendingPathComponent("SKILL.md"))
  let library = try Library(home: root)
  try library.apply(library.preview(name: "review", harness: .claude, deploy: false))
  try library.saveProfile("QA", assets: try library.state().assets.map(\.id))
  let model = Model()
  model.home = root
  model.library = try library.state()
  #expect(model.review == nil)
  model.plan(["review"], .codex, true)
  try await waitForSave(model)
  #expect(model.review?.plans.first?.harness == .codex)
  #expect(model.review?.plans.first?.overlapWarning != nil)
  #expect(
    !FileManager.default.fileExists(
      atPath: root.appendingPathComponent(".agents/skills/review").path))
}

@Test func gitWelcomeShareEligibility() {
  let edit = TeamRepo.File(path: "AGENTS.md", state: .changed)
  func status(_ files: [TeamRepo.File], remote: String? = "origin") -> TeamRepo.Status {
    TeamRepo.Status(
      root: URL(fileURLWithPath: "/tmp"), branch: "main", upstream: nil, remote: remote,
      files: files)
  }
  #expect(status([edit]).shareBlocker == nil)
  #expect(status([edit], remote: nil).shareBlocker != nil)
  #expect(status([TeamRepo.File(path: "CLAUDE.local.md", state: .personal)]).shareBlocker != nil)
  #expect(status([edit, TeamRepo.File(path: "CLAUDE.md", state: .conflicted)]).shareBlocker != nil)
  var first = status([edit])
  first.hasCommit = false
  #expect(first.shareBlocker != nil)
}
