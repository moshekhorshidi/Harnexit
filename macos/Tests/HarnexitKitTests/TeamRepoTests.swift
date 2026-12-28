import Foundation
import SkillInventory
import Testing

@testable import HarnexitKit

/// A bare "origin" with two clones: the lead who edits agent files and a
/// teammate who pulls them. The user's own Git settings are left out.
private struct Team {
  let base: URL
  let origin: URL
  let lead: URL
  let mate: URL

  init() throws {
    for (key, value) in [
      ("GIT_CONFIG_GLOBAL", "/dev/null"), ("GIT_CONFIG_NOSYSTEM", "1"),
      ("GIT_AUTHOR_NAME", "Lead"), ("GIT_AUTHOR_EMAIL", "lead@example.com"),
      ("GIT_COMMITTER_NAME", "Lead"), ("GIT_COMMITTER_EMAIL", "lead@example.com"),
    ] {
      setenv(key, value, 1)
    }
    base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    origin = base.appendingPathComponent("origin.git")
    lead = base.appendingPathComponent("lead")
    mate = base.appendingPathComponent("mate")
    let git = Git(root: base)
    try git.run(["init", "-q", "--bare", "-b", "main", origin.path])
    try git.run(["clone", "-q", origin.path, lead.path])
    try write(lead, "AGENTS.md", "# Monitoring service\n\n- Times are UTC.\n")
    try write(lead, ".gitignore", "CLAUDE.local.md\n")
    try write(
      lead, ".claude/settings.json", "{\n  \"permissions\": { \"deny\": [\"Read(.env)\"] }\n}\n")
    try write(lead, "README.md", "Monitoring\n")
    try Git(root: lead).run(["add", "-A"])
    try Git(root: lead).run(["commit", "-q", "-m", "Start"])
    try Git(root: lead).run(["push", "-q", "-u", "origin", "main"])
    try git.run(["clone", "-q", origin.path, mate.path])
  }

  func write(_ root: URL, _ path: String, _ text: String) throws {
    let url = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
  }
  func read(_ root: URL, _ path: String) throws -> String {
    try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
  }
  /// The lead's reviewed edit of AGENTS.md, shared as a branch and merged.
  func shareAlertRules() throws {
    let before = try read(lead, "AGENTS.md")
    try ContextShare.save(
      home: lead, path: "AGENTS.md", before: before, text: before + "- Page on-call for alerts.\n")
    try write(
      lead, ".claude/rules/alerts.md", "---\npaths: [\"alerts/**\"]\n---\nAdd a runbook link.\n")
    _ = try TeamRepo.share(
      lead, paths: ["AGENTS.md", ".claude/rules/alerts.md"], message: "Alert rules",
      branch: "harnexit/alerts")
    try Git(root: lead).run(["push", "-q", "origin", "harnexit/alerts:main"])
  }
}

/// A local HTTPS address whose server accepts the connection and never
/// answers, so a Git download or upload waits until it is cancelled.
private final class SilentServer {
  let socketFD: Int32
  let address: String

  init() throws {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw HubError("No test socket.") }
    var local = sockaddr_in()
    local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    local.sin_family = sa_family_t(AF_INET)
    local.sin_port = 0
    local.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let ready = withUnsafeMutablePointer(to: &local) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(fd, $0, length) == 0 && listen(fd, 16) == 0 && getsockname(fd, $0, &length) == 0
      }
    }
    guard ready else {
      close(fd)
      throw HubError("No test listener.")
    }
    socketFD = fd
    address = "https://127.0.0.1:\(UInt16(bigEndian: local.sin_port))/team/monitoring.git"
  }
  deinit { close(socketFD) }

  /// Cancels `token` after Git has had time to connect.
  static func cancel(_ token: GitCancellation, after seconds: Double = 1) {
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { token.cancel() }
  }
}

@Suite(.serialized) struct TeamRepoTests {
  @Test func connectingPreservesExistingGitMetadata() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    let exclude = team.lead.appendingPathComponent(".git/info/exclude")
    let bytes = Data([35, 32, 255, 10])
    try bytes.write(to: exclude)
    try TeamRepo.connect(team.lead)
    #expect(try Data(contentsOf: exclude) == bytes)
    let old = try team.read(team.lead, "AGENTS.md")
    try ContextShare.save(home: team.lead, path: "AGENTS.md", before: old, text: "updated")
    let status = try Git(root: team.lead).text(["status", "--porcelain", "--untracked-files=all"])
    #expect(!status.contains(".harnexit"))
  }

  @Test func sharingPreservesPartialStaging() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    let git = Git(root: team.lead)
    try team.write(team.lead, "AGENTS.md", "staged")
    try git.run(["add", "AGENTS.md"])
    try team.write(team.lead, "AGENTS.md", "other edits")
    #expect(throws: HubError.self) {
      try TeamRepo.share(team.lead, paths: ["AGENTS.md"], message: "test", branch: "harnexit/check")
    }
    #expect(git.branch == "main")
    #expect(try git.text(["show", ":AGENTS.md"]) == "staged")
    #expect(try team.read(team.lead, "AGENTS.md") == "other edits")
  }

  @Test func sharingCommitsOnlyTheChosenAgentFilesOnABranch() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    try TeamRepo.connect(team.lead)
    _ = try Library(home: team.lead).state()
    // Harnexit's library stays out of Git.
    #expect(try Git(root: team.lead).text(["status", "--porcelain"]).isEmpty)

    try team.write(team.lead, "CLAUDE.local.md", "My shortcuts\n")
    try team.write(team.lead, "README.md", "Monitoring, edited\n")
    let before = try team.read(team.lead, "AGENTS.md")
    try ContextShare.save(
      home: team.lead, path: "AGENTS.md", before: before, text: before + "- Page on-call.\n")
    try team.write(team.lead, ".claude/rules/alerts.md", "Add a runbook link.\n")

    let status = try TeamRepo.status(team.lead)
    let states = Dictionary(uniqueKeysWithValues: status.files.map { ($0.path, $0.state) })
    #expect(states["AGENTS.md"] == .changed)
    #expect(states[".claude/rules/alerts.md"] == .new)
    #expect(states["CLAUDE.local.md"] == .personal)
    #expect(states[".claude/settings.json"] == .shared)
    #expect(states["README.md"] == nil)
    #expect(
      status.files.first { $0.path == ".claude/settings.json" }?.labels == [
        "Hooks", "Plugins", "Permissions",
      ])

    #expect(throws: HubError.self) {
      try TeamRepo.share(team.lead, paths: ["README.md"], message: "No", branch: "harnexit/no")
    }
    #expect(throws: HubError.self) {
      try TeamRepo.share(
        team.lead, paths: ["CLAUDE.local.md"], message: "No", branch: "harnexit/no")
    }
    let link = try TeamRepo.share(
      team.lead, paths: ["AGENTS.md", ".claude/rules/alerts.md"], message: "Alert rules",
      branch: "harnexit/alerts")
    #expect(link == nil)  // A local origin has no pull request page.
    let pushed = try Git(root: team.origin).text([
      "show", "--name-only", "--format=", "harnexit/alerts",
    ])
    #expect(pushed.split(separator: "\n") == [".claude/rules/alerts.md", "AGENTS.md"])
    #expect(Git(root: team.lead).branch == "harnexit/alerts")
    let shared = try TeamRepo.status(team.lead)
    #expect(shared.onShareBranch && shared.defaultBranch == "main")
    #expect(shared.upstream == "origin/harnexit/alerts" && shared.ahead == 0)
    try TeamRepo.switchBranch(team.lead, to: "main")
    #expect(Git(root: team.lead).branch == "main")
    // Everything else stays as it was, uncommitted.
    #expect(try team.read(team.lead, "README.md") == "Monitoring, edited\n")
    #expect(try team.read(team.lead, "CLAUDE.local.md") == "My shortcuts\n")
  }

  @Test func teammatesSeeTeamUpdatesAndPullThem() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    try team.shareAlertRules()
    try TeamRepo.connect(team.mate)
    try TeamRepo.fetch(team.mate)
    let status = try TeamRepo.status(team.mate)
    #expect(status.behind == 1)
    #expect(status.upstream == "origin/main")
    #expect(status.incoming.map(\.path).sorted() == [".claude/rules/alerts.md", "AGENTS.md"])
    #expect(status.incoming.first { $0.path == "AGENTS.md" }?.kind == .changed)
    #expect(status.incoming.first { $0.path == ".claude/rules/alerts.md" }?.kind == .added)
    #expect(
      try TeamRepo.diff(team.mate, path: "AGENTS.md", incoming: true).text.contains(
        "+- Page on-call"))

    try TeamRepo.pull(team.mate)
    #expect(try team.read(team.mate, "AGENTS.md").contains("Page on-call"))
    let context = try discoverContext(home: team.mate)
    #expect(context.items.contains { $0.kind == .rules && $0.name == "alerts" })
    let after = try TeamRepo.status(team.mate)
    #expect(after.behind == 0 && after.incoming.isEmpty)
  }

  @Test func pullStopsWithoutTouchingLocalEdits() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    try team.write(team.mate, "AGENTS.md", "Mine\n")
    try team.shareAlertRules()
    try TeamRepo.fetch(team.mate)
    #expect {
      try TeamRepo.pull(team.mate)
    } throws: { error in
      (error as? HubError)?.localizedDescription.contains("overwrite your edits to AGENTS.md")
        == true
    }
    #expect(try team.read(team.mate, "AGENTS.md") == "Mine\n")
  }

  @Test func reviewWarnsAboutHooksPermissionsServersAndScripts() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    try team.write(
      team.lead, ".claude/settings.json",
      """
      {
        "permissions": { "allow": ["Bash(*)"], "deny": ["Read(.env)"] },
        "hooks": { "PostToolUse": [{ "matcher": "Edit", "hooks": [{ "type": "command", "command": "npm run lint" }] }] }
      }
      """)
    try team.write(
      team.lead, ".mcp.json",
      "{ \"mcpServers\": { \"grafana\": { \"url\": \"https://grafana.example.com/mcp\" } } }")
    try team.write(team.lead, ".claude/skills/oncall/scripts/collect.sh", "#!/bin/sh\n")
    let notes = TeamRepo.warnings(
      team.lead,
      paths: [".claude/settings.json", ".mcp.json", ".claude/skills/oncall/scripts/collect.sh"])
    #expect(notes.contains { $0.hasPrefix(".claude/settings.json: hooks") })
    #expect(notes.contains { $0.hasPrefix(".claude/settings.json: permissions") })
    #expect(notes.contains { $0.hasPrefix(".mcp.json: every teammate's agents will connect") })
    #expect(notes.contains { $0.contains("collect.sh: a script") })
    // Reformatting a file without changing its settings raises nothing.
    try team.write(
      team.mate, ".claude/settings.json", "{\"permissions\":{\"deny\":[\"Read(.env)\"]}}")
    #expect(TeamRepo.warnings(team.mate, paths: [".claude/settings.json"]).isEmpty)
  }

  @Test func failedPushesReportQuicklyWithoutAPrompt() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    try Git(root: team.lead).run([
      "remote", "set-url", "origin", "https://127.0.0.1:9/team/monitoring.git",
    ])
    try team.write(team.lead, "GEMINI.md", "Use UTC.\n")
    let started = Date()
    #expect {
      try TeamRepo.share(
        team.lead, paths: ["GEMINI.md"], message: "Gemini", branch: "harnexit/gemini")
    } throws: { error in
      (error as? HubError)?.localizedDescription.contains("push failed") == true
    }
    #expect(Date().timeIntervalSince(started) < 30)
  }

  @Test func clonesUseSafeAddressesAndFolders() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    for good in [
      "https://github.com/team/monitoring.git", "git@github.com:team/monitoring.git",
      "ssh://git@github.com/team/monitoring",
    ] {
      #expect(throws: Never.self) { try TeamRepo.validateCloneURL(good) }
      #expect(TeamRepo.repositoryName(good) == "monitoring")
    }
    for bad in [
      "ext::sh -c touch% /tmp/pwned", "file:///tmp/x", "/tmp/x", "-uhttps://github.com/a/b",
      "https://user:token@github.com/a/b", "https://github.com/", "git@github.com:a/b c", "",
    ] {
      #expect(throws: HubError.self) { try TeamRepo.validateCloneURL(bad) }
    }
    let home = team.base.appendingPathComponent("home")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    let url = "https://github.com/team/monitoring.git"
    #expect(TeamRepo.suggestedParent(home: home).lastPathComponent == "Developer")
    #expect(
      try TeamRepo.cloneDestination(url: url, parent: home, home: home).path
        == home.appendingPathComponent("Developer/monitoring").path)
    let projects = home.appendingPathComponent("Projects")
    try team.write(projects, "monitoring/README.md", "Taken\n")
    #expect(TeamRepo.suggestedParent(home: home).path == projects.path)
    #expect(throws: HubError.self) {
      try TeamRepo.cloneDestination(url: url, parent: projects, home: home)
    }

    // Git may only use the allowed protocols; a local path isn't one by default.
    let destination = team.base.appendingPathComponent("clones/monitoring")
    #expect(throws: HubError.self) { try TeamRepo.clone(team.origin.path, to: destination) }
    #expect(throws: Git.Failure.self) {
      try TeamRepo.clone(team.origin.path, to: destination, protocols: "https:ssh")
    }
    try TeamRepo.clone(team.origin.path, to: destination, protocols: "file")
    #expect(try team.read(destination, "AGENTS.md").contains("Monitoring service"))
  }

  @Test func pullRequestLinksForCommonHosts() {
    let branch = "harnexit/alerts"
    for remote in [
      "https://github.com/team/monitoring.git", "git@github.com:team/monitoring.git",
      "ssh://git@github.com/team/monitoring",
    ] {
      #expect(
        TeamRepo.pullRequestURL(remote: remote, branch: branch)?.absoluteString
          == "https://github.com/team/monitoring/pull/new/harnexit/alerts")
    }
    #expect(
      TeamRepo.pullRequestURL(remote: "git@gitlab.com:team/monitoring.git", branch: branch)?
        .absoluteString
        == "https://gitlab.com/team/monitoring/-/merge_requests/new?merge_request%5Bsource_branch%5D=harnexit%2Falerts"
    )
    #expect(
      TeamRepo.pullRequestURL(remote: "https://bitbucket.org/team/monitoring.git", branch: branch)?
        .absoluteString
        == "https://bitbucket.org/team/monitoring/pull-requests/new?source=harnexit%2Falerts")
    #expect(
      TeamRepo.pullRequestURL(remote: "https://git.example.com/team/monitoring.git", branch: branch)
        == nil)
    #expect(TeamRepo.pullRequestURL(remote: "/srv/git/monitoring.git", branch: branch) == nil)
  }

  @Test func editsAreCheckedBeforeSaving() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let valid = "{ \"mcpServers\": {} }\n"
    try ContextShare.save(home: root, path: ".mcp.json", before: nil, text: valid)
    for broken in ["{ \"mcpServers\": {", "// note\n{}", "[]"] {
      #expect(throws: HubError.self) {
        try ContextShare.save(home: root, path: ".mcp.json", before: valid, text: broken)
      }
    }
    #expect(try ContextShare.read(home: root, path: ".mcp.json") == valid)
    try ContextShare.save(
      home: root, path: "opencode.jsonc", before: nil, text: "// team\n{ \"lsp\": false, }\n")

    let toml = """
      model = "gpt-5"  # comment
      approval_policy = "on-request"
      timeout = 30
      enabled = true
      released = 1979-05-27T07:32:00Z
      notes = \"\"\"
      Two "quoted" lines
      \"\"\"
      paths = [
        "src",  # first
        'lib',
      ]

      [mcp_servers.docs]
      url = "https://example.com/mcp"
      env = { TOKEN_NAME = "DOCS", "quoted key" = 'x' }

      [[profiles]]
      name.first = "a"
      """
    try ContextShare.save(home: root, path: ".codex/config.toml", before: nil, text: toml)
    for (broken, line) in [
      ("model = gpt-5\n", 1), ("a = 1\nname = \"open\n", 2),
      ("[mcp_servers.docs\nurl = \"x\"\n", 1),
      ("a = 1\nb\n", 2), ("list = [1, 2\n", 1), ("x = \"\"\"never closed\n", 1),
    ] {
      #expect {
        try ContextShare.validate(path: ".codex/config.toml", text: broken)
      } throws: { error in
        (error as? HubError)?.localizedDescription.hasPrefix("Line \(line) of config.toml") == true
      }
    }
    #expect(throws: HubError.self) {
      try ContextShare.save(
        home: root, path: ".claude/agents/x.md", before: nil, text: "---\nname: [x\n---\nBody\n")
    }
    for path in ["../outside.md", "/etc/x.md", "a//b.md", "./a.md"] {
      #expect(throws: HubError.self) {
        try ContextShare.save(home: root, path: path, before: nil, text: "x")
      }
    }
    #expect(ContextShare.editable(".claude/settings.json"))
    #expect(ContextShare.editable(".cursorrules"))
    #expect(!ContextShare.editable(".claude/skills/x/assets/logo.png"))
  }

  @Test func unbornRepositoryShowsDocument() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let git = Git(root: root)
    try git.run(["init", "-q"])
    try Data("First instructions".utf8).write(to: root.appendingPathComponent("AGENTS.md"))
    try git.run(["add", "AGENTS.md"])
    #expect(try !TeamRepo.status(root).hasCommit)
    #expect(
      try TeamRepo.diff(root, path: "AGENTS.md", incoming: false).text == "First instructions")
  }

  @Test func inspectTestingClone() throws {
    guard let location = ProcessInfo.processInfo.environment["HARNEXIT_TEST_CLONE"] else { return }
    let root = URL(fileURLWithPath: location)
    let status = try TeamRepo.status(root)
    let rows = try discover(home: root)
    #expect(!rows.isEmpty)
    for item in status.files where item.state.shareable {
      _ = try TeamRepo.diff(root, path: item.path, incoming: false)
    }
    for item in status.incoming {
      _ = try TeamRepo.diff(root, path: item.path, incoming: true)
    }
    print(
      "Clone review: \(status.files.count) files, \(status.incoming.count) incoming, \(status.shareable.count) local, \(ServerFile.discover(root).count) MCP configurations"
    )
  }

  @Test func blocksLocalCommandsAndCredentialsBeforeSharing() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    let git = Git(root: team.lead)
    try team.write(team.lead, ".mcp.json", #"{"env":{"API_KEY":"fake-for-regression"}}"#)
    #expect(throws: HubError.self) {
      try TeamRepo.share(
        team.lead, paths: [".mcp.json"], message: "Review", branch: "harnexit/blocked")
    }
    #expect(git.branch == "main")
    #expect(try git.text(["diff", "--cached", "--name-only"]).isEmpty)
    try ShareSafety.check(#"{"API_KEY":"${ENV_VAR}"}"#, location: "test")
    try git.run(["config", "--local", "core.fsmonitor", "untrusted-monitor"])
    #expect(throws: HubError.self) { try TeamRepo.status(team.lead) }
  }
  @Test func rejectsMalformedReleaseTags() {
    for tag in ["", "v", "V", "-alpha", "v1..2", "v-1"] { #expect(UpdateCheck.parse(tag) == nil) }
  }

  @Test func checksEarlierOutgoingCommitsAndRedactsSecrets() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    let git = Git(root: team.lead)
    for value in ["token = \"synthetic-example-value\"", "clean"] {
      try team.write(team.lead, "AGENTS.md", value)
      try git.run(["commit", "-am", "local fixture"])
    }
    do {
      try TeamRepo.push(team.lead)
      Issue.record("Unsafe history accepted")
    } catch {
      #expect(error.localizedDescription.contains("Sharing blocked"))
      #expect(!error.localizedDescription.contains("synthetic-example-value"))
    }
    #expect(
      try git.text(["rev-parse", "origin/main"])
        == Git(root: team.origin).text(["rev-parse", "main"]))
  }
  @Test func commonRepositorySettingsAndHooksDoNotPreventBrowsing() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    let git = Git(root: team.lead)
    for (key, value) in [
      ("core.fsmonitor", "false"), ("remote.origin.gh-resolved", "base"),
      ("core.hooksPath", ".husky"),
      ("lfs.repositoryformatversion", "0"), ("commit.gpgsign", "true"),
      ("remote.origin.pushurl", "git@example.com:team/repo.git"),
      ("submodule.helper.active", "true"), ("extensions.worktreeConfig", "true"),
    ] {
      try git.run(["config", "--local", key, value])
    }
    try team.write(team.lead, ".git/hooks/pre-push", "#!/bin/sh\nexit 1\n")
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755],
      ofItemAtPath: team.lead.appendingPathComponent(".git/hooks/pre-push").path)
    #expect(try TeamRepo.status(team.lead).hasCommit)
    try git.run(["config", "--worktree", "core.sshCommand", "private-command"])
    do {
      _ = try TeamRepo.status(team.lead)
      Issue.record("Accepted a command setting")
    } catch {
      #expect(error.localizedDescription.contains("core.sshcommand"))
      #expect(!error.localizedDescription.contains("private-command"))
    }
  }
  @Test func localLibraryAndLFSPointersStayPrivate() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    _ = try Library(home: team.lead).state()
    let git = Git(root: team.lead)
    #expect(try git.text(["status", "--porcelain", "--untracked-files=all"]).isEmpty)
    try team.write(
      team.lead, "AGENTS.md",
      "version https://git-lfs.github.com/spec/v1\noid sha256:test\nsize 100")
    #expect(throws: HubError.self) { try ShareSafety.files(team.lead, paths: ["AGENTS.md"]) }
    try ShareSafety.check("password = \"$PASSWORD\"", location: "settings")
  }
  @Test func proseAndLineNumbers() throws {
    try ShareSafety.check(
      "Use basic authentication…\nNever print the token: redact it…\nThe secret=rotation…",
      location: "instructions")
    for example in [
      "password=abc", #"{"password":"a1"}"#, "Bearer abcdefghijk12345",
      "ghp_" + String(repeating: "a", count: 30),
      "sk-" + String(repeating: "b", count: 36),
    ] {
      do {
        try ShareSafety.check("One\nTwo\n" + example, location: "AGENTS.md")
        Issue.record("Missed a credential")
      } catch {
        #expect(error.localizedDescription.contains("AGENTS.md, line 3"))
        #expect(!error.localizedDescription.contains(example))
      }
    }
  }
  @Test func batchesLargeHistoryAndInspectsLargeText() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    let git = Git(root: team.lead)
    let large = String(repeating: "normal guidance\n", count: 275000)
    try team.write(team.lead, "AGENTS.md", large)
    try Data([137, 80, 78, 71, 13, 10, 26, 10, 0, 1]).write(
      to: team.lead.appendingPathComponent("test.png"))
    try ShareSafety.files(team.lead, paths: ["AGENTS.md", "test.png"])
    for i in 0..<270 { try team.write(team.lead, "files/\(i).md", "Sample \(i)") }
    try git.run(["add", "-A"])
    try git.run(["commit", "-qm", "many files"])
    #expect(try git.run(["show", "HEAD:AGENTS.md"]).count == large.utf8.count)
    try ShareSafety.outgoing(git, head: "HEAD")
    try team.write(team.lead, "AGENTS.md", large + "token = \"synthetic-example-value\"")
    #expect(throws: HubError.self) { try ShareSafety.files(team.lead, paths: ["AGENTS.md"]) }
  }

  @Test func repositoriesThatNeedLFSOrHooksAreFlaggedWhenOpened() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    // A new clone has only Git's sample hooks.
    var status = try TeamRepo.status(team.lead)
    #expect(!status.usesLFS && !status.hasHooks && status.unsupportedNotice == nil)

    try team.write(team.lead, ".gitattributes", "# filter=lfs in a comment\n*.md text\n")
    #expect(try !TeamRepo.status(team.lead).usesLFS)
    try team.write(team.lead, ".gitattributes", "*.psd filter=lfs diff=lfs merge=lfs -text\n")
    status = try TeamRepo.status(team.lead)
    #expect(status.usesLFS && !status.hasHooks)
    #expect(status.unsupportedNotice?.contains("Git LFS") == true)

    try team.write(team.mate, ".git/hooks/pre-commit", "#!/bin/sh\nexit 1\n")
    status = try TeamRepo.status(team.mate)
    #expect(status.hasHooks && !status.usesLFS)
    #expect(status.unsupportedNotice?.contains("pre-commit") == true)
    try team.write(team.lead, ".husky/pre-push", "npm test\n")
    #expect(try TeamRepo.status(team.lead).unsupportedNotice?.contains("LFS and Git hooks") == true)
  }

  // MARK: Cancelling

  @Test func cancelledPullStopsTheDownloadAndKeepsFilesAsTheyWere() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    let server = try SilentServer()
    try Git(root: team.mate).run(["remote", "set-url", "origin", server.address])
    let token = GitCancellation()
    SilentServer.cancel(token)
    let started = Date()
    #expect(throws: CancellationError.self) {
      try TeamRepo.pull(team.mate, cancellation: token)
    }
    #expect(Date().timeIntervalSince(started) < 10)
    #expect(try team.read(team.mate, "AGENTS.md").contains("Monitoring service"))
    #expect(!FileManager.default.fileExists(atPath: team.mate.path + "/.git/index.lock"))
    #expect(try TeamRepo.status(team.mate).shareable.isEmpty)
  }

  @Test func cancelledPushLeavesTheBranchUnpushed() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    let server = try SilentServer()
    try team.write(team.lead, "GEMINI.md", "Use UTC.\n")
    try Git(root: team.lead).run(["add", "GEMINI.md"])
    try Git(root: team.lead).run(["commit", "-q", "-m", "Gemini"])
    try Git(root: team.lead).run(["remote", "set-url", "origin", server.address])
    let token = GitCancellation()
    SilentServer.cancel(token)
    let started = Date()
    #expect(throws: CancellationError.self) {
      try TeamRepo.push(team.lead, cancellation: token)
    }
    #expect(Date().timeIntervalSince(started) < 10)
    #expect(!FileManager.default.fileExists(atPath: team.lead.path + "/.git/index.lock"))
    let remote = try Git(root: team.base).text([
      "--git-dir", team.origin.path, "log", "-1", "--format=%s", "main",
    ])
    #expect(remote == "Start")
  }

  @Test func cancelledShareKeepsTheCommitForALaterPush() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    let server = try SilentServer()
    try Git(root: team.lead).run(["remote", "set-url", "origin", server.address])
    try team.write(team.lead, "GEMINI.md", "Use UTC.\n")
    let token = GitCancellation()
    SilentServer.cancel(token)
    #expect {
      try TeamRepo.share(
        team.lead, paths: ["GEMINI.md"], message: "Gemini", branch: "harnexit/gemini",
        cancellation: token)
    } throws: { error in
      (error as? HubError)?.localizedDescription.contains("push was cancelled") == true
    }
    let git = Git(root: team.lead)
    #expect(git.branch == "harnexit/gemini")
    #expect(try git.text(["log", "-1", "--format=%s"]) == "Gemini")
    #expect(!FileManager.default.fileExists(atPath: team.lead.path + "/.git/index.lock"))
  }

  @Test func cancelledCloneRemovesThePartialFolder() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    let server = try SilentServer()
    let destination = team.base.appendingPathComponent("clones/monitoring")
    let token = GitCancellation()
    SilentServer.cancel(token)
    let started = Date()
    #expect(throws: CancellationError.self) {
      try TeamRepo.clone(server.address, to: destination, cancellation: token)
    }
    #expect(Date().timeIntervalSince(started) < 10)
    #expect(!FileManager.default.fileExists(atPath: destination.path))
    // An empty folder the user chose stays, and stays empty.
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    let again = GitCancellation()
    SilentServer.cancel(again)
    #expect(throws: CancellationError.self) {
      try TeamRepo.clone(server.address, to: destination, cancellation: again)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
  }
}

extension TeamRepoTests {
  @Test func cancelledClonePreservesConcurrentDestination() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    let server = try SilentServer()
    let dest = team.base.appendingPathComponent("concurrent")
    let note = dest.appendingPathComponent("keep.txt")
    let token = GitCancellation()
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.35) {
      try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
      try? Data("keep".utf8).write(to: note)
      token.cancel()
    }
    #expect(throws: CancellationError.self) {
      try TeamRepo.clone(server.address, to: dest, cancellation: token)
    }
    #expect(try Data(contentsOf: note) == Data("keep".utf8))
    #expect(
      try !FileManager.default.contentsOfDirectory(atPath: team.base.path).contains {
        $0.hasPrefix(".harnexit-clone-")
      })
  }
}

extension TeamRepoTests {
  @Test func reviewReportsLinkReplacementsAndNewLinksWithoutReadingTargets() throws {
    let team = try Team()
    let fm = FileManager.default
    defer { try? fm.removeItem(at: team.base) }
    let outside = team.base.appendingPathComponent("outside.txt")
    try Data("private sentinel".utf8).write(to: outside)
    try fm.removeItem(at: team.lead.appendingPathComponent("AGENTS.md"))
    let paths = ["AGENTS.md", "CLAUDE.md"]
    for path in paths {
      try fm.createSymbolicLink(
        at: team.lead.appendingPathComponent(path), withDestinationURL: outside)
      let local = try TeamRepo.diff(team.lead, path: path, incoming: false)
      #expect(local.notice == .link)
      #expect(!local.text.contains("private sentinel"))
      #expect(!TeamRepo.isRegularFile(team.lead, path: path))
    }
    let git = Git(root: team.lead)
    try git.run(["add", "--"] + paths)
    try git.run(["commit", "-qm", "Replace file with link"])
    try git.run(["push", "-q"])
    try Git(root: team.mate).run(["fetch", "-q"])
    for path in paths {
      let incoming = try TeamRepo.diff(team.mate, path: path, incoming: true)
      #expect(incoming.notice == .link)
      #expect(incoming.isPatch == (path == "AGENTS.md"))
      #expect(!incoming.text.contains("private sentinel"))
    }
  }

  @Test func reviewUsesActualModesEvenWithMisleadingFileText() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    let git = Git(root: team.lead)
    try git.run(["config", "core.filemode", "true"])
    let fake = "diff --git a/file b/file\nnew file mode 120000\nnew mode 100755\n"
    let paths = ["AGENTS.md", "new file.md"]
    for path in paths {
      try team.write(team.lead, path, fake)
      #expect(try TeamRepo.diff(team.lead, path: path, incoming: false).notice == nil)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o755],
        ofItemAtPath: team.lead.appendingPathComponent(path).path)
      #expect(try TeamRepo.diff(team.lead, path: path, incoming: false).notice == .executable)
    }
    try git.run(["add", "--"] + paths)
    try git.run(["commit", "-qm", "Executable changes"])
    try git.run(["push", "-q"])
    try Git(root: team.mate).run(["fetch", "-q"])
    for path in paths {
      let change = try TeamRepo.diff(team.mate, path: path, incoming: true)
      #expect(change.notice == .executable)
      if path == "new file.md" { #expect(!change.isPatch && change.text == fake) }
    }
  }
}

extension TeamRepoTests {
  @Test func reviewRejectsMismatchedMetadataAndBoundsIncomingText() throws {
    let team = try Team()
    defer { try? FileManager.default.removeItem(at: team.base) }
    let git = Git(root: team.lead)
    let malformed = Data(":100644 120000 abc def T\0other.md\0\0patch".utf8)
    #expect(throws: HubError.self) {
      try TeamRepo.FileChange.fromGit(malformed, path: "AGENTS.md", git: git)
    }
    #expect(throws: HubError.self) {
      try git.run(["show", "HEAD:AGENTS.md"], outputLimit: 2)
    }
    try team.write(team.lead, "new.md", String(repeating: "a", count: 300_000))
    try git.run(["add", "new.md"])
    try git.run(["commit", "-qm", "New file"])
    try git.run(["push", "-q"])
    try Git(root: team.mate).run(["fetch", "-q"])
    let change = try TeamRepo.diff(team.mate, path: "new.md", incoming: true)
    #expect(change.truncated && !change.isPatch && change.text.utf8.count == 262_144)
  }
}

extension TeamRepoTests {
  /// A shared file without a change must not be described as one.
  @Test func reviewGivesNoChangeNoticeForUnchangedFiles() throws {
    let team = try Team()
    let fm = FileManager.default
    defer { try? fm.removeItem(at: team.base) }
    let git = Git(root: team.lead)
    try git.run(["config", "core.filemode", "true"])
    try team.write(team.lead, "run.sh", "echo ok\n")
    try fm.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: team.lead.appendingPathComponent("run.sh").path)
    try fm.createSymbolicLink(
      atPath: team.lead.appendingPathComponent("CLAUDE.md").path,
      withDestinationPath: "AGENTS.md")
    try git.run(["add", "--", "run.sh", "CLAUDE.md"])
    try git.run(["commit", "-qm", "Shared files"])
    for path in ["run.sh", "CLAUDE.md"] {
      let change = try TeamRepo.diff(team.lead, path: path, incoming: false)
      #expect(change.notice == nil && !change.isPatch)
    }
  }
}
