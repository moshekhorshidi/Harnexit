import Foundation
import Testing

@testable import HarnexitKit
@testable import SkillInventory

private func folder() throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}
private func write(_ home: URL, _ path: String, _ text: String) throws {
  let url = home.appendingPathComponent(path)
  try FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  try Data(text.utf8).write(to: url)
}
private let fixture = URL(fileURLWithPath: #filePath)
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  .deletingLastPathComponent().appendingPathComponent("tests/fixtures/home")

@Suite struct ContextTests {
  @Test func fixtureHasEveryKindWithItsReaders() throws {
    let found = try discoverContext(home: fixture)
    #expect(found.issues.isEmpty)
    func items(_ kind: ContextKind) -> [ContextItem] { found.items.filter { $0.kind == kind } }
    // OpenCode reads the user CLAUDE.md when it has no AGENTS.md of its own.
    #expect(items(.instructions).map(\.path) == [".claude/CLAUDE.md", ".codex/AGENTS.md"])
    #expect(items(.instructions)[0].readers == [.claude, .opencode])
    let agent = try #require(items(.subagents).first)
    #expect(agent.name == "reviewer" && agent.readers == [.claude, .cursor])
    #expect(agent.detail == "Reviews a change for correctness before it is merged.")
    #expect(items(.hooks).map(\.detail) == ["1 handler · Edit|Write"])
    #expect(items(.plugins).map(\.name) == ["formatter@example", "legacy@example", "docs@example"])
    #expect(items(.plugins).map(\.detail) == ["On", "Off", "On"])
    let permissions = items(.permissions).map(\.detail)
    #expect(permissions[0] == "allow 1 · defaultMode: plan · deny 1")
    #expect(
      permissions[1]
        == "approval_policy: on-request · sandbox_mode: workspace-write · sandbox_workspace_write")
    #expect(permissions[2] == "1 rule")
    for kind in [ContextKind.scripts, .assets, .references] {
      #expect(items(kind).map(\.readers) == [[.antigravityCLI]])
    }
    #expect(items(.scripts)[0].detail == "1 file: collect.sh")
  }

  @Test func previewsShowOnlyTheChosenSection() throws {
    let found = try discoverContext(home: fixture)
    let hooks = try #require(found.items.first { $0.kind == .hooks })
    let text = try contextPreview(home: fixture, item: hooks)
    #expect(text.contains("npm run lint") && !text.contains("enabledPlugins"))
    let codex = try #require(
      found.items.first { $0.kind == .permissions && $0.path.hasSuffix(".toml") })
    let toml = try contextPreview(home: fixture, item: codex)
    #expect(toml.contains("sandbox_mode") && toml.contains("network_access"))
    #expect(!toml.contains("docs@example"))
    let folder = try #require(found.items.first { $0.kind == .references })
    #expect(try contextPreview(home: fixture, item: folder) == "checklist.md")
  }

  @Test func readersFollowWhichFilesExist() throws {
    let home = try folder()
    try write(home, "AGENTS.md", "# Shared")
    var found = try discoverContext(home: home)
    #expect(found.items[0].readers.first == .claude)
    try write(home, "CLAUDE.md", "@AGENTS.md")
    try write(home, "AGENTS.override.md", "Codex only")
    found = try discoverContext(home: home)
    let agents = try #require(found.items.first { $0.path == "AGENTS.md" })
    #expect(!agents.readers.contains(.claude) && !agents.readers.contains(.codex))
    let claude = try #require(found.items.first { $0.path == "CLAUDE.md" })
    #expect(claude.readers == [.claude])
  }

  @Test func linksAreListedButNeverOpened() throws {
    let home = try folder()
    let outside = try folder()
    try write(outside, "secret.md", "outside the workspace")
    try FileManager.default.createDirectory(
      at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      at: home.appendingPathComponent("CLAUDE.md"),
      withDestinationURL: outside.appendingPathComponent("secret.md"))
    try FileManager.default.createSymbolicLink(
      at: home.appendingPathComponent(".claude/agents"), withDestinationURL: outside)
    let found = try discoverContext(home: home)
    let link = try #require(found.items.first)
    #expect(link.linked && link.detail == "Linked file")
    #expect(throws: HubError.self) { try contextPreview(home: home, item: link) }
    #expect(found.issues.contains { $0.path == ".claude/agents" })
    #expect(!found.items.contains { $0.kind == .subagents })
  }

  @Test func settingsParsersHandleCommentsAndTables() throws {
    let jsonc = try SettingsFile(
      #"""
      {
        // A comment, and a URL that is not a comment.
        "plugins": ["https://example.org/plugin.js", { "package": "audit" },],
        /* block */ "permissions": [],
      }
      """#, toml: false)
    #expect(
      jsonc.entries(of: "plugins", kind: .plugins).map(\.name) == [
        "https://example.org/plugin.js", "audit",
      ])
    #expect(!jsonc.has("permissions"))
    let toml = try SettingsFile(
      #"""
      model = "gpt"
      notes = """
      [hooks]
      not a table
      """

      [plugins."a.b@market"]
      enabled = false

      [[hooks.PreToolUse]]
      matcher = "shell"
      [[hooks.PreToolUse.hooks]]
      command = "check"
      [[hooks.PreToolUse.hooks]]
      command = "log"
      """#, toml: true)
    #expect(
      toml.entries(of: "plugins", kind: .plugins).map { "\($0.name) \($0.detail)" } == [
        "a.b@market Off"
      ])
    #expect(
      toml.entries(of: "hooks", kind: .hooks).map { "\($0.name) \($0.detail)" } == [
        "PreToolUse 2 handlers"
      ])
    #expect(!toml.has("approval_policy"))
  }

  @Test func subagentsConvertAndNameWhatTheyLose() throws {
    let source = """
      ---
      name: reviewer
      description: "Reviews: correctness"
      tools: Read, Grep
      model: inherit
      ---
      Report bugs.
      """
    let cursor = ContextShare.Target(path: ".cursor/agents/reviewer.md", readers: [.cursor])
    let (text, notes) = try ContextShare.convert(
      source, kind: .subagents, from: ".claude/agents/reviewer.md", to: cursor)
    #expect(text == "---\nname: reviewer\ndescription: 'Reviews: correctness'\n---\nReport bugs.")
    #expect(notes.contains { $0.contains("limits what this agent may do (tools)") })
    #expect(notes.contains { $0.contains("model, tools") })

    let opencode = ContextShare.Target(path: ".opencode/agents/reviewer.md", readers: [.opencode])
    #expect(
      try ContextShare.convert(source, kind: .subagents, from: "", to: opencode).0
        .contains("mode: subagent"))

    let codex = ContextShare.Target(path: ".codex/agents/reviewer.toml", readers: [.codex])
    let toml = try ContextShare.convert(source, kind: .subagents, from: "", to: codex).0
    #expect(
      toml
        == "name = \"reviewer\"\ndescription = \"Reviews: correctness\"\ndeveloper_instructions = '''\nReport bugs.\n'''\n"
    )
    #expect(throws: HubError.self) {
      try ContextShare.convert("---\nname: x\n---\nBody", kind: .subagents, from: "", to: codex)
    }
  }

  @Test func rulesKeepTheirTrigger() throws {
    let claudeRule = "---\npaths:\n  - \"src/**/*.ts\"\n---\nValidate input."
    let cursor = ContextShare.Target(path: ".cursor/rules/api.mdc", readers: [.cursor])
    #expect(
      try ContextShare.convert(claudeRule, kind: .rules, from: ".claude/rules/api.md", to: cursor).0
        == "---\nglobs: src/**/*.ts\nalwaysApply: false\n---\nValidate input.")
    let google = ContextShare.Target(path: ".agents/rules/api.md", readers: [.antigravity])
    #expect(
      try ContextShare.convert(claudeRule, kind: .rules, from: ".claude/rules/api.md", to: google).0
        .hasPrefix("---\ntrigger: glob\nglobs: src/**/*.ts\n"))
    let picked = "---\ndescription: Use for database work\nalwaysApply: false\n---\nUse migrations."
    let claude = ContextShare.Target(path: ".claude/rules/db.md", readers: [.claude])
    let (text, notes) = try ContextShare.convert(
      picked, kind: .rules, from: ".cursor/rules/db.mdc", to: claude)
    #expect(text == "Use migrations.")
    #expect(notes.contains { $0.contains("always loaded") })
    #expect(
      try ContextShare.convert(picked, kind: .rules, from: ".cursor/rules/db.mdc", to: google).0
        .hasPrefix("---\ntrigger: model_decision\n"))
  }

  @Test func copiesAreReviewedAndKeepThePreviousVersion() throws {
    let home = try folder()
    try write(home, "CLAUDE.md", "# Team rules\n")
    var item = try #require(try discoverContext(home: home).items.first)
    let targets = ContextShare.targets(for: item, userScope: false)
    #expect(targets.map(\.path) == ["AGENTS.md", "GEMINI.md"])

    let created = try ContextShare.plan(home: home, item: item, target: targets[0])
    #expect(created.before == nil)
    #expect(try ContextShare.apply(home: home, plan: created) == nil)
    let agents = home.appendingPathComponent("AGENTS.md")
    #expect(try String(contentsOf: agents, encoding: .utf8) == "# Team rules\n")
    let mode = try FileManager.default.attributesOfItem(atPath: agents.path)[.posixPermissions]
    #expect((mode as? Int).map { $0 & 0o044 } == 0o044)

    // A second plan replaces the file and keeps the old text in the vault.
    try write(home, "CLAUDE.md", "# Team rules\n\nRun tests.\n")
    item = try #require(try discoverContext(home: home).items.first { $0.path == "CLAUDE.md" })
    let replace = try ContextShare.plan(home: home, item: item, target: targets[0])
    #expect(replace.before == "# Team rules\n" && replace.change != nil)
    let kept = try #require(try ContextShare.apply(home: home, plan: replace))
    #expect(kept.hasPrefix(".harnexit/replaced/"))
    #expect(
      try String(contentsOf: home.appendingPathComponent(kept), encoding: .utf8) == "# Team rules\n"
    )

    // Someone edits the destination after the review: nothing is written.
    try write(home, "CLAUDE.md", "# Newer\n")
    item = try #require(try discoverContext(home: home).items.first { $0.path == "CLAUDE.md" })
    let stale = try ContextShare.plan(home: home, item: item, target: targets[0])
    try write(home, "AGENTS.md", "edited meanwhile")
    #expect(throws: HubError.self) { try ContextShare.apply(home: home, plan: stale) }
    #expect(try String(contentsOf: agents, encoding: .utf8) == "edited meanwhile")
  }

  @Test func linkedDestinationsAreNotReplaced() throws {
    let home = try folder()
    let outside = try folder()
    try write(outside, "target.md", "outside")
    try write(home, "CLAUDE.md", "# Rules")
    try FileManager.default.createSymbolicLink(
      at: home.appendingPathComponent("AGENTS.md"),
      withDestinationURL: outside.appendingPathComponent("target.md"))
    let item = try #require(try discoverContext(home: home).items.first { $0.path == "CLAUDE.md" })
    #expect(throws: HubError.self) {
      try ContextShare.plan(
        home: home, item: item, target: ContextShare.Target(path: "AGENTS.md", readers: [.codex]))
    }
    #expect(
      try String(contentsOf: outside.appendingPathComponent("target.md"), encoding: .utf8)
        == "outside")
  }

  @Test func updateStatusComparesVersions() {
    func status(_ code: Int, _ tag: String = "", _ page: String = "", current: String = "0.3.0")
      -> UpdateCheck.Status
    {
      let body = #"{"tag_name": "\#(tag)", "html_url": "\#(page)"}"#
      return UpdateCheck.status(code: code, body: Data(body.utf8), current: current)
    }
    #expect(status(404) == .noRelease)
    #expect(status(200, "v0.3.0") == .upToDate(latest: "0.3.0"))
    #expect(status(200, "v0.2.9") == .upToDate(latest: "0.2.9"))
    let page = "https://github.com/moshekhorshidi/Harnexit/releases/tag/v0.4.0"
    #expect(status(200, "v0.4.0", page) == .available(version: "0.4.0", page: URL(string: page)!))
    #expect(
      status(200, "v1.0", "https://evil.example/download")
        == .available(version: "1.0.0", page: UpdateCheck.releasesPage))
    #expect(
      status(200, "0.3.1-beta.2", current: "0.3.0")
        == .available(version: "0.3.1", page: UpdateCheck.releasesPage))
    if case .failed = status(500) {} else { Issue.record("Expected a failure for HTTP 500") }
    if case .failed = status(200, "nightly") {
    } else {
      Issue.record("Expected a failure for a bad tag")
    }
  }
}

extension ContextTests {
  @Test func editsCompareExactFileBytes() throws {
    let home = try folder()
    defer { try? FileManager.default.removeItem(at: home) }
    let path = "AGENTS.md"
    let disk = "e\u{301}"
    try write(home, path, disk)
    #expect(throws: HubError.self) {
      try ContextShare.save(home: home, path: path, before: "é", text: "new")
    }
    #expect(try Data(contentsOf: home.appendingPathComponent(path)) == Data(disk.utf8))
  }

  @Test func consecutiveSavesKeepDistinctRecoverableCopies() throws {
    let home = try folder()
    defer { try? FileManager.default.removeItem(at: home) }
    let path = "AGENTS.md"
    try write(home, path, "first")
    for (before, after) in [("first", "second"), ("second", "third")] {
      let kept = try #require(
        try ContextShare.save(home: home, path: path, before: before, text: after))
      #expect(try String(contentsOf: home.appendingPathComponent(kept)) == before)
    }
    #expect(throws: HubError.self) {
      try ContextShare.save(
        home: home, path: path, before: "third", text: String(repeating: "x", count: 4_194_305))
    }
    #expect(try ContextShare.read(home: home, path: path) == "third")
  }
}

@Test func specialistTemplatesRoundTrip() throws {
  #expect(Templates.agents.count == 8)
  let targets = ContextShare.destinations(kind: .subagents, name: "review", userScope: false)
  let md = try Templates.specialist(
    name: "review", description: "Review changes", prompt: "Check tests", model: "sonnet",
    limited: true, target: targets[0])
  let copy = try Templates.duplicate(md, path: targets[0].path, name: "second")
  let info = try Templates.inspect(copy, path: targets[0].path)
  #expect(info.fields["name"] == "second")
  #expect(info.access.contains("Grep"))
  let codex = try Templates.specialist(
    name: "review", description: "Review changes", prompt: "Check tests", model: "", limited: true,
    target: targets[2])
  let converted = try ContextShare.convert(
    codex, kind: .subagents, from: targets[2].path, to: targets[0])
  #expect(converted.0.contains("Check tests"))
  #expect(throws: HubError.self) {
    try Templates.specialist(
      name: "review", description: " ", prompt: "Check", model: "", limited: false,
      target: targets[0])
  }
}

@Test func recommendationsProtectExistingWork() throws {
  let home = try folder()
  defer { try? FileManager.default.removeItem(at: home) }
  let target = ContextShare.destinations(kind: .instructions, name: "name", userScope: false)[0]
  try write(home, target.path, "Existing")
  try write(home, ".harnex/marker", "")
  let selected = [Templates.practices[0]]
  let after = try Templates.append(selected, to: "Existing", target: target)
  #expect(after.hasPrefix("Existing"))
  #expect(throws: HubError.self) { try Templates.append(selected, to: after, target: target) }
  let backup = try #require(
    try ContextShare.save(home: home, path: target.path, before: "Existing", text: after))
  #expect(backup.hasPrefix(".harnex/replaced/"))
  #expect(
    try String(contentsOf: home.appendingPathComponent(backup), encoding: .utf8) == "Existing")
  #expect(throws: HubError.self) {
    try ContextShare.save(home: home, path: target.path, before: "Existing", text: "Stale")
  }
}

@Test func currentBranding() throws {
  let root = fixture.deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()
  for path in [
    "README.md", "SECURITY.md", "macos/Info.plist", "scripts/build-macos", "docs/architecture.md",
    "docs/release-review.md",
  ] {
    let document = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    #expect(
      document.range(of: #"\b(Harnex|Team repo|Harness Hub)\b"#, options: .regularExpression) == nil
    )
  }
}

@Test func legacyBranchAndAgentEditing() throws {
  let status = TeamRepo.Status(
    root: fixture, branch: "harnex/review", upstream: nil, defaultBranch: "main", remote: nil,
    files: [])
  #expect(status.onShareBranch)
  let home = try folder()
  defer { try? FileManager.default.removeItem(at: home) }
  let target = ContextShare.destinations(kind: .subagents, name: "agent", userScope: false)[0]
  let original = "---\nname: agent\ndescription: Review\ncustom: untouched\n---\nInspect code."
  try ContextShare.save(home: home, path: target.path, before: nil, text: original)
  let edited = try Templates.replacingPrompt(
    in: original, path: target.path, with: "Inspect tests.")
  try ContextShare.save(home: home, path: target.path, before: original, text: edited)
  let copy = try Templates.duplicate(edited, path: target.path, name: "second")
  #expect(copy.contains("custom: untouched"))
  #expect(try ContextShare.read(home: home, path: target.path) == edited)
  let codex = ContextShare.destinations(kind: .subagents, name: "agent", userScope: false)[2]
  let toml = try ContextShare.convert(edited, kind: .subagents, from: target.path, to: codex).0
  #expect(try Templates.inspect(toml, path: codex.path).body == "Inspect tests.")
  let cursor = ContextShare.destinations(kind: .rules, name: "review", userScope: false)[1]
  let rule = try Templates.append([Templates.practices[1]], to: nil, target: cursor)
  #expect(rule.contains("alwaysApply: true"))
}
