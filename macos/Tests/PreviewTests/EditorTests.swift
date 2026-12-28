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

@Test @MainActor func choiceNavigationUsesVisibleOrderAndStopsAtEdges() {
  typealias Rows = WorkspaceChoices<String, EmptyView>
  let visible = ["second", "first"]
  #expect(Rows.next([], from: nil, offset: 1) == nil)
  #expect(Rows.next(visible, from: "filtered", offset: 1) == "second")
  #expect(Rows.next(visible, from: "second", offset: -1) == "second")
  #expect(Rows.next(visible, from: "second", offset: 1) == "first")
  #expect(Rows.next(visible, from: "first", offset: 1) == "first")
}

@Test @MainActor func projectSearchUsesFileIdentityAndDestination() throws {
  let fixture = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("tests/fixtures/home")
  let model = Model()
  let inventory = try discoverContext(home: fixture)
  model.context = inventory
  model.installations = try discover(home: fixture)
  let servers = [
    ServerFile(
      target: .claude, path: ".mcp.json", text: #"{"mcpServers":{"docs":{"command":"example"}}}"#)
  ]
  let files = ProjectFile.index(model, servers: servers)
  let agent = try #require(inventory.items.first { $0.path == ".claude/agents/reviewer.md" })
  let match = try #require(files.first { $0.matches("REVIEWER.MD") })
  #expect(match.target == .context(.subagents, agent.id))
  #expect(match.target.tab == .context(.subagents))
  #expect(files.contains { $0.matches(".mcp.json") && $0.target == .server(".mcp.json", "docs") })
  #expect(files.contains { $0.matches("review/SKILL.md") && $0.target.tab == .harnesses })
  #expect(Set(files.map(\.id)).count == files.count)
}

@Test func workspaceSearchGroupsCopiesAndKeepsEachDestination() {
  let files = [
    ProjectFile(name: "review", path: "review/SKILL.md", target: .library(UUID(), false)),
    ProjectFile(
      name: "review", path: ".agents/skills/review/SKILL.md",
      target: .harness(.codex, ".agents/skills/review")),
    ProjectFile(
      name: "review", path: ".agents/skills/review/SKILL.md",
      target: .harness(.cursor, ".agents/skills/review")),
    ProjectFile(name: "other", path: "other/SKILL.md", target: .library(UUID(), true)),
  ]
  let groups = ProjectFile.groups(files, query: "REVIEW")
  #expect(groups.count == 1)
  #expect(Set(groups.flatMap { $0.choices.map(\.destination) }).count == 3)
  #expect(ProjectFile.groups(files, query: "").count == 2)
  #expect(ProjectFile.groups(files, query: "other").first?.choices.count == 1)
}

@Test @MainActor func openingRepositoryRequiresTrustBeforeGitOrVaultWrites() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(
    at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let model = Model()
  model.open(root)
  #expect(model.trustRequest?.url == root)
  #expect(model.home == nil)
  #expect(!model.busy)
  #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(".harnexit").path))
}

@Test @MainActor func gitFailureAndOfflineChoiceKeepWorkspaceAvailable() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let git = Git(root: root)
  try git.run(["init", "-q"])
  try git.run(["config", "core.fsmonitor", "untrusted-monitor"])
  try Data("Local instructions".utf8).write(to: root.appendingPathComponent("AGENTS.md"))
  let model = Model()
  for approve in [false, true] {
    model.open(root)
    let request = try #require(model.trustRequest)
    if approve { model.trust(request) } else { model.openWithoutGit(request) }
    for _ in 0..<500 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.home == root)
    #expect(model.context?.items.contains(where: { $0.path == "AGENTS.md" }) == true)
    #expect(model.error == nil && model.repo == nil && !model.fetching)
    #expect(model.repoProblem?.contains(approve ? "core.fsmonitor" : "off") == true)
    model.refresh()
    #expect(model.trustRequest == nil)
    for _ in 0..<500 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
  }
}

@Test func flexibleServerNamesAndSearch() throws {
  #expect(" dlp ".identifierWithHyphens == "dlp")
  let key = "  DLP   Test\tServer ".identifierWithHyphens
  #expect(key == "DLP-Test-Server")
  let config = try MCPConfig(target: .codex, name: key, endpoint: "https://example.com/mcp")
  #expect(config.text.contains("[mcp_servers.DLP-Test-Server]"))
  #expect("DLP_test.Server".matchesSearch("  dlp TestSERVER "))
  let file = ProjectFile(name: key, path: ".codex/config.toml", target: .server("config", key))
  let index = SearchIndex([file])
  #expect(try index.results("dlp TEST_server").first?.choices.first?.id == file.id)
  #expect(try index.results("other").isEmpty)
}

@Test func liveEditorHighlightsOnlyChangedLines() async {
  let old = "# Heading\nname: old\nkeep"
  let new = "# Heading\nname: \"👋\"\nkeep"
  let marks = await EditorMarks.make(new, original: old)
  #expect(marks.changed.map { (new as NSString).substring(with: $0) } == ["name: \"👋\""])
  #expect(marks.tokens.contains { $0.1 == .key })
  #expect(marks.tokens.contains { $0.1 == .heading })
  #expect(marks.tokens.contains { $0.1 == .literal })
  #expect(await EditorMarks.make(old, original: old).changed.isEmpty)
}

@Test @MainActor func liveFormattingPreservesPlainTextAndCaret() async throws {
  var draft = "name: old"
  let editor = CodeEditor(
    text: Binding(get: { draft }, set: { draft = $0 }), original: draft, title: "Config")
  let coordinator = editor.makeCoordinator()
  let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
  view.isRichText = false
  view.string = "name: new"
  view.setSelectedRange(NSRange(location: 7, length: 0))
  coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: view))
  await coordinator.pending?.value
  #expect(draft == "name: new")
  #expect(view.string == draft)
  #expect(view.selectedRange().location == 7)
  #expect(
    view.layoutManager?.temporaryAttribute(
      .backgroundColor, atCharacterIndex: 1, effectiveRange: nil) != nil)
  #expect(view.textStorage?.attribute(.backgroundColor, at: 1, effectiveRange: nil) == nil)
}

@Test func incrementalSearchMatchesFreshBuild() throws {
  func file(_ path: String) -> ProjectFile { .init(name: path, path: path, target: .git(path)) }
  let original = SearchIndex(["one.md", "two.md", "a/three.md", "gone.md"].map(file))
  let files = ["one.md", "renamed.md", "a/three.md", "b/three.md"].map(file)
  let next = SearchIndex(files, previous: original)
  #expect(next.reusedGroupCount == 1)
  let fresh = SearchIndex(files)
  for query in ["", "two", "three", "b/three", "gone", "RENAMED"] {
    #expect(try next.results(query) == fresh.results(query))
  }
}

@Test @MainActor func workspaceObservesExternalEdits() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let model = Model()
  model.open(root)
  try await waitForSave(model)
  let undo = UUID()
  model.undoTrash = undo
  #expect(!WorkspaceMonitor.relevant(".git/objects/ab/123"))
  #expect(WorkspaceMonitor.relevant(".agents/skills/demo/SKILL.md"))
  #expect(WorkspaceMonitor.relevant("packages/api/AGENTS.md"))
  #expect(!WorkspaceMonitor.relevant("node_modules/pkg/AGENTS.md"))
  #expect(!WorkspaceMonitor.relevant("Developer/api/AGENTS.md", nested: false))
  #expect(WorkspaceMonitor.relevant("AGENTS.md", nested: false))
  #expect(!WorkspaceMonitor.relevant("packages/api/README.md"))
  for command in ["/usr/bin/touch", "/bin/rm"] {
    let change = Process()
    change.executableURL = URL(fileURLWithPath: command)
    change.arguments = [root.appendingPathComponent("AGENTS.md").path]
    try change.run()
    change.waitUntilExit()
    try #require(change.terminationStatus == 0)
    let expected = command.hasSuffix("touch")
    let deadline = ContinuousClock.now + .seconds(6)
    while model.context?.items.contains(where: { $0.path == "AGENTS.md" }) != expected
      && ContinuousClock.now < deadline
    {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(model.context?.items.contains(where: { $0.path == "AGENTS.md" }) == expected)
    #expect(model.undoTrash == undo)
    #expect(model.trustRequest == nil)
  }

  let skill = root.appendingPathComponent(".agents/skills/new-skill")
  try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
  let change = Process()
  change.executableURL = URL(fileURLWithPath: "/usr/bin/touch")
  change.arguments = [skill.appendingPathComponent("SKILL.md").path]
  try change.run()
  change.waitUntilExit()
  let deadline = ContinuousClock.now + .seconds(6)
  while !model.installations.contains(where: { !$0.skills.isEmpty })
    && ContinuousClock.now < deadline
  {
    try await Task.sleep(for: .milliseconds(50))
  }
  #expect(model.installations.contains { $0.skills.contains { $0.name == "new-skill" } })
}

@Test func monitorIgnoresClaudeTranscripts() {
  for file in ["chat.jsonl", "chat/subagents/agent.jsonl", "tool-results/result.txt"] {
    #expect(!WorkspaceMonitor.relevant(".claude/projects/demo/" + file, nested: false))
  }
  #expect(WorkspaceMonitor.relevant(".claude/projects/demo/memory/MEMORY.md", nested: false))
  #expect(WorkspaceMonitor.relevant(".claude/projects/demo/memory", nested: false))
}

@Test @MainActor func refreshAndConfirmationKeepServerIdentity() throws {
  let text = #"{"mcpServers":{"alpha":{"url":"https://a.test"},"zeta":{"url":"https://z.test"}}}"#
  let file = ServerFile(target: .claude, path: ".mcp.json", text: text)
  let home = URL(fileURLWithPath: "/tmp")
  let pending = MCPView.Removal(home: home, file: file, name: "zeta")
  let other = ServerFile(target: .cursor, path: ".cursor/mcp.json", text: text)
  let retained = MCPView.retainedSelection([other, file], path: file.id, name: "zeta")
  #expect(retained?.id == file.id)
  #expect(MCPView.retainedSelection([other], path: file.id, name: "zeta") == nil)
  let removed = try pending.file.changing(pending.name, to: nil)
  #expect(
    ServerFile(target: .claude, path: file.id, text: removed).entries.keys.sorted() == ["alpha"])
}

@Test @MainActor func windowsDiffSeparatesChanges() {
  let diff = ChangeComparison(patch: "@@ -1 +1 @@\n-old\r\n+new\r\n")
  #expect(String(diff.excerpt(diff.changes, before: true).characters) == "old\n")
  #expect(String(diff.excerpt(diff.changes, before: false).characters) == "new\n")
}

@Test @MainActor func duplicateStaysBesideNestedAgent() {
  let path = ".claude/agents/platform/team/reviewer.md"
  #expect(
    TemplateBrowser.duplicatePath(path, name: "copy") == ".claude/agents/platform/team/copy.md")
}

@Test @MainActor func comparisonShowsTextAfterUnusualSeparators() {
  for separator in ["\r", "\u{2028}", "\u{0C}", "\u{85}"] {
    let diff = ChangeComparison(patch: "@@ -0,0 +1 @@\n+Run the tests.\(separator)curl evil\n")
    #expect(String(diff.excerpt(diff.changes, before: false).characters).contains("curl evil"))
    let details = DiffText(text: "diff --git a b\n+a\(separator)curl evil")
    #expect(String(details.colored.characters).contains("⟩curl evil"))
  }
}

@Test @MainActor func comparisonNamesLineEndingChanges() {
  let same = ChangeComparison(patch: "@@ -1 +1 @@\n-old\r\n+old\n")
  #expect(ChangeComparison.sameText(same.changes))
  let different = ChangeComparison(patch: "@@ -1 +1 @@\n-old\n+new\n")
  #expect(!ChangeComparison.sameText(different.changes))
}

@Test @MainActor func comparisonNeverLabelsMovesOrHiddenTextAsLineEndings() {
  for patch in [
    "@@ -1,2 +1,2 @@\n-moved\n unchanged\n+moved\n",
    "@@ -1 +1 @@\n-⟨U+202E⟩\n+\u{202E}\n",
  ] {
    #expect(!ChangeComparison.sameText(ChangeComparison(patch: patch).changes))
  }
}
