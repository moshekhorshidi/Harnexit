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
  @Test func launchOnlyShowsApplicableCriticalFixes() throws {
    func status(_ threshold: String, current: String = "0.7.6") throws -> UpdateCheck.Status {
      let body = try JSONSerialization.data(withJSONObject: [
        "tag_name": "v0.8.1",
        "body": "Notes\r\n<!-- harnexit-critical-before: " + threshold + " -->\r\n",
      ])
      return UpdateCheck.status(code: 200, body: body, current: current)
    }
    #expect(
      try status("0.8.0").launchNotice
        == .available(version: "0.8.1", page: UpdateCheck.releasesPage, critical: true))
    #expect(try status("0.8.0", current: "0.8.0").launchNotice == nil)
    for value in ["", "bad", "0.9.0", "0.7.6", "0.8.0-beta"] {
      let result = try status(value)
      #expect(result == .available(version: "0.8.1", page: UpdateCheck.releasesPage))
      #expect(result.launchNotice == nil)
    }
    #expect(UpdateCheck.Status.failed("Offline").launchNotice == nil)
  }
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

  @Test func instructionFilesInSubfoldersAreListed() throws {
    let home = try folder()
    defer { try? FileManager.default.removeItem(at: home) }
    try write(home, "AGENTS.md", "# Team")
    try write(home, "packages/api/AGENTS.md", "# API\n\nRun the API tests.")
    try write(home, "packages/api/AGENTS.override.md", "Codex only")
    try write(home, "packages/web/CLAUDE.md", "# Web")
    try write(home, "docs/GEMINI.md", "# Docs")
    try write(home, "a/b/c/d/e/f/AGENTS.md", "Six folders down")
    try write(home, "a/b/c/d/e/f/g/AGENTS.md", "Too deep")
    for skipped in ["node_modules/pkg", ".git/x", "build", "vendor/lib", ".claude/worktrees/w"] {
      try write(home, skipped + "/AGENTS.md", "Skipped")
    }
    let outside = try folder()
    defer { try? FileManager.default.removeItem(at: outside) }
    try write(outside, "AGENTS.md", "outside the workspace")
    try FileManager.default.createSymbolicLink(
      at: home.appendingPathComponent("linked"), withDestinationURL: outside)

    let found = try discoverContext(home: home)
    let paths = found.items.filter { $0.kind == .instructions }.map(\.path)
    #expect(
      Set(paths) == [
        "AGENTS.md", "packages/api/AGENTS.md", "packages/api/AGENTS.override.md",
        "packages/web/CLAUDE.md", "docs/GEMINI.md", "a/b/c/d/e/f/AGENTS.md",
      ])
    let api = try #require(found.items.first { $0.path == "packages/api/AGENTS.md" })
    #expect(api.name == "AGENTS.md" && api.detail == "API")
    #expect(api.note == "Read when an agent works in packages/api.")
    #expect(!api.readers.contains(.codex) && !api.readers.contains(.claude))
    let report = try WorkspaceDoctor.scan(
      home: home, installations: [], context: found, managedRoot: home)
    #expect(report.findings.contains { $0.category == .override && $0.path == api.path })
    #expect(found.items.first { $0.path == "AGENTS.md" }?.readers.contains(.codex) == true)
    let web = try #require(found.items.first { $0.path == "packages/web/CLAUDE.md" })
    #expect(web.readers == [.claude])
    #expect(try contextPreview(home: home, item: api).contains("Run the API tests."))
    #expect(found.issues.isEmpty)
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

/// Managed files sit outside the workspace, so a fake root stands in for `/`.
@Test func managedSettingsAreListedByNameWithoutTheirValues() throws {
  let root = try folder()
  defer { try? FileManager.default.removeItem(at: root) }
  #expect(ManagedSettings.scan(root: root, user: "lead").isEmpty)
  let secret = UUID().uuidString
  let claude = "Library/Application Support/ClaudeCode/"
  try write(
    root, claude + "managed-settings.json",
    "{\"permissions\":{\"deny\":[\"Bash(curl:*)\"]},\"env\":{\"TOKEN\":\"\(secret)\"}}")
  try write(root, claude + "managed-settings.d/20-network.json", "{\"sandbox\":{}}")
  try write(root, claude + "managed-settings.d/10-hooks.json", "{\"hooks\":{}}")
  try write(root, claude + "managed-settings.d/.hidden.json", "{}")
  try write(root, claude + "managed-settings.d/notes.txt", "ignored")
  try write(root, claude + "CLAUDE.md", "# \(secret)\n\nNo customer data in prompts.")
  try write(
    root, "etc/codex/requirements.toml",
    """
    # Set by IT
    allowed_approval_policies = ["on-request", "untrusted"]
    notes = [
      "token=\(secret)",
    ]
    summary = \"\"\"
    key = \(secret)
    \"\"\"
    [mcp_servers.docs]
    url = "https://example.invalid"
    """)
  let outside = try folder()
  defer { try? FileManager.default.removeItem(at: outside) }
  try write(outside, "settings.json", "{\"linked\":true}")
  try FileManager.default.createSymbolicLink(
    at: root.appendingPathComponent(claude + "managed-mcp.json"),
    withDestinationURL: outside.appendingPathComponent("settings.json"))
  let profile = try PropertyListSerialization.data(
    fromPropertyList: ["permissions": ["deny": ["Read(.env)"]]], format: .xml, options: 0)
  try write(root, "Library/Managed Preferences/lead/com.anthropic.claudecode.plist", "")
  try profile.write(
    to: root.appendingPathComponent(
      "Library/Managed Preferences/lead/com.anthropic.claudecode.plist"))

  let found = ManagedSettings.scan(root: root, user: "lead")
  #expect(
    found.map(\.label) == [
      "Managed settings", "Managed settings (drop-in)", "Managed settings (drop-in)",
      "Managed instructions", "Requirements", "Configuration profile",
    ])
  #expect(found[0].detail == "Sets env, permissions" && found[0].readers == [.claude])
  #expect(found[1].path.hasSuffix("10-hooks.json") && found[2].path.hasSuffix("20-network.json"))
  #expect(found[3].detail == "Managed instructions present. Contents hidden.")
  #expect(found[4].detail == "Sets allowed_approval_policies, notes, summary, mcp_servers")
  #expect(found[4].readers == [.codex])
  #expect(found[5].detail == "Sets permissions")
  #expect(!found.contains { $0.detail.contains(secret) || $0.detail.contains("token") })
  // A linked file is never opened.
  #expect(!found.contains { $0.path.hasSuffix("managed-mcp.json") })
}

@Test func instructionsWithoutAPermissionRuleAreHinted() throws {
  #expect(WorkspaceDoctor.restrictions("Never force-push to main.") == ["push"])
  #expect(WorkspaceDoctor.restrictions("You should never publish secrets.") == ["publish"])
  #expect(WorkspaceDoctor.restrictions("Push often. Deploy on green.").isEmpty)
  #expect(WorkspaceDoctor.restrictions("Never. Push anyway.").isEmpty)

  let home = try folder()
  defer { try? FileManager.default.removeItem(at: home) }
  try write(
    home, "AGENTS.md",
    "# Team\n\nNever push to main.\nDon't run rm -rf on the build folder.\nDo not deploy on Fridays.\n"
  )
  try write(home, "packages/web/CLAUDE.md", "# Web\n\nRun the web tests first.\n")
  try write(home, ".claude/settings.json", "{\"permissions\":{\"deny\":[\"Bash(git push:*)\"]}}")
  let empty = try folder()
  defer { try? FileManager.default.removeItem(at: empty) }
  func scan(_ root: URL) throws -> WorkspaceDoctor {
    let rows = try discover(home: root)
    return try WorkspaceDoctor.scan(
      home: root, installations: rows, context: discoverContext(home: root, installations: rows),
      managedRoot: empty)
  }
  let report = try scan(home)
  let hints = report.findings.filter { $0.category == .unenforced }
  #expect(hints.map(\.path) == ["AGENTS.md"])
  #expect(
    hints.first?.detail
      == "Says not to rm, deploy, but no permission rule for its tools mentions them.")
  #expect(report.summary.contains("Instructions without a permission rule: 1"))
  #expect(!report.summary.contains("deploy"))

  try write(
    home, ".claude/settings.json",
    "{\"permissions\":{\"deny\":[\"Bash(git push:*)\",\"Bash(rm:*)\"],\"ask\":[\"Bash(npm run deploy)\"]}}"
  )
  #expect(try scan(home).findings.filter { $0.category == .unenforced }.isEmpty)
}

@Test func managedFilesIgnoreIntermediateLinksAndRecognizeCodexDefaults() throws {
  let root = try folder()
  let outside = try folder()
  defer { for dir in [root, outside] { try? FileManager.default.removeItem(at: dir) } }
  try write(outside, "codex/managed_config.toml", "model = \"hidden\"")
  let etc = root.appendingPathComponent("etc")
  try FileManager.default.createSymbolicLink(at: etc, withDestinationURL: outside)
  #expect(ManagedSettings.scan(root: root).isEmpty)
  try FileManager.default.removeItem(at: etc)
  try write(root, "etc/codex/managed_config.toml", "model = \"hidden\"")
  #expect(ManagedSettings.scan(root: root).map(\.detail) == ["Sets model"])
}
