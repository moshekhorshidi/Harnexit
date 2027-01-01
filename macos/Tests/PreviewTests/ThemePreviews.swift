import AppKit
import HarnexitKit
import SwiftUI
import Testing

@testable import HarnexitApp

// Opt-in snapshots of real views. Use a disposable copy for the library and its overlap warning.
@Test @MainActor func themePreviews() async throws {
  guard let path = ProcessInfo.processInfo.environment["HARNEXIT_THEME_SCREENSHOTS"] else { return }
  let fm = FileManager.default
  let output = URL(fileURLWithPath: path)
  try fm.createDirectory(at: output, withIntermediateDirectories: true)
  let fixture = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("tests/fixtures/home")
  let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try fm.copyItem(at: fixture, to: home)
  defer { try? fm.removeItem(at: home) }
  let library = try Library(home: home)
  let source = try library.preview(name: "review", harness: .claude, deploy: false)
  try library.apply(source)
  let sync = try library.preview(name: "review", harness: .codex, deploy: true)
  #expect(sync.overlapWarning != nil)
  let model = Model()
  model.home = URL(fileURLWithPath: "/Example workspace")
  model.installations = try discover(home: home)
  model.library = try library.state()
  model.context = try discoverContext(home: home)
  model.update = .available(version: "0.4.0", page: UpdateCheck.releasesPage)
  // A model whose folder exists on disk, for screens that read files.
  try MCPConfig(
    target: .claude, name: "microsoft-learn", endpoint: "https://learn.microsoft.com/api/mcp"
  ).create(in: home)
  if ProcessInfo.processInfo.environment["HARNEXIT_MCP_ONLY"] != nil {
    try Data(#"{"mcp":{"docs":{"type":"remote","url":"https://example.org/docs"}}}"#.utf8)
      .write(to: home.appendingPathComponent("opencode.json"))
    let config = home.appendingPathComponent(".codex/config.toml")
    try Data("[mcp_servers.docs]\nurl = \"https://example.org/docs\"\n".utf8).write(to: config)
  }
  let live = Model()
  live.home = home
  live.installations = model.installations
  live.library = model.library
  live.context = model.context
  let welcome = Model()
  welcome.update = .upToDate(latest: "0.3.0")

  // A team repository: the fixture committed once, then edited here, with two
  // files the team changed that aren't pulled yet.
  for (key, value) in [
    ("GIT_CONFIG_GLOBAL", "/dev/null"), ("GIT_CONFIG_NOSYSTEM", "1"),
    ("GIT_AUTHOR_NAME", "Lead"), ("GIT_AUTHOR_EMAIL", "lead@example.com"),
    ("GIT_COMMITTER_NAME", "Lead"), ("GIT_COMMITTER_EMAIL", "lead@example.com"),
  ] {
    setenv(key, value, 1)
  }
  let clone = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    .appendingPathComponent("monitoring")
  try fm.createDirectory(at: clone.deletingLastPathComponent(), withIntermediateDirectories: true)
  try fm.copyItem(at: fixture, to: clone)
  defer { try? fm.removeItem(at: clone.deletingLastPathComponent()) }
  let git = Git(root: clone)
  try git.run(["init", "-q", "-b", "main"])
  try git.run(["add", "-A"])
  try git.run(["commit", "-q", "-m", "Start"])
  try TeamRepo.connect(clone)
  let settings = clone.appendingPathComponent(".claude/settings.json")
  try Data(
    try String(contentsOf: settings, encoding: .utf8)
      .replacingOccurrences(of: "npm run lint", with: "npm run lint && npm test").utf8
  ).write(to: settings)
  try Data("# Monitoring service\n\n- Times are UTC.\n- Every alert links a runbook.\n".utf8)
    .write(to: clone.appendingPathComponent("AGENTS.md"))
  try Data("Personal notes\n".utf8).write(to: clone.appendingPathComponent("CLAUDE.local.md"))
  let local = try TeamRepo.status(clone)
  let team = Model()
  team.home = clone
  team.context = try discoverContext(home: clone)
  team.library = try Library(home: clone).state()
  team.repos = [clone.path, "/Users/lead/Developer/payments"]
  team.repo = TeamRepo.Status(
    root: clone, branch: "main", upstream: "origin/main", defaultBranch: "main",
    remote: "git@github.com:team/monitoring.git", behind: 2, files: local.files,
    incoming: [
      TeamRepo.Change(path: ".cursor/rules/alerts.mdc", kind: .added),
      TeamRepo.Change(path: ".mcp.json", kind: .changed),
    ])
  model.repo = team.repo
  let unconnected = Model()
  unconnected.home = home
  unconnected.library = model.library
  unconnected.repos = team.repos
  _ = NSApplication.shared
  let icon = fixture.deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("macos/Icon/AppIcon.png")
  NSApp.applicationIconImage = NSImage(contentsOf: icon)

  let emptyLibrary = Model()
  emptyLibrary.home = home
  let firstCommit = Model()
  firstCommit.home = clone
  firstCommit.repo = TeamRepo.Status(
    root: clone, branch: "main", upstream: nil, remote: nil,
    files: [TeamRepo.File(path: "AGENTS.md", state: .new)])
  firstCommit.repo?.hasCommit = false
  let firstProject = Model()
  firstProject.home = home
  firstProject.library = model.library
  try library.saveProfile("QA", assets: try library.state().assets.map(\.id))
  model.library = try library.state()
  live.library = model.library
  let repairsOnly = ProcessInfo.processInfo.environment["HARNEXIT_REPAIRS_ONLY"] != nil
  let repairHome = repairsOnly ? try largeRepairDemo() : nil
  defer { if let repairHome { try? fm.removeItem(at: repairHome) } }
  if let repairHome {
    live.home = repairHome
    live.healthReport = try WorkspaceDoctor.scan(
      home: repairHome, installations: discover(home: repairHome),
      context: discoverContext(home: repairHome))
  }
  for panel in PanelSize.allCases {
    for dark in [false, true] {
      // 110% bold is a common reading setup; check that Home still fits.
      for scale in [1.0, 1.1, TextScale.range.upperBound] {
        let display = DisplaySettings(textScale: scale, boldText: scale == 1.1)
        let suffix = panel.rawValue + "-" + (dark ? "dark" : "light") + "-\(Int(scale * 100))"
        func render<V: View>(
          _ name: String, _ content: V, sheet: Bool = false, model: Model = model
        ) async throws {
          if ProcessInfo.processInfo.environment["HARNEXIT_LAUNCH_ONLY"] != nil
            && !["doctor", "welcome", "commands"].contains(name)
          {
            return
          }
          if ProcessInfo.processInfo.environment["HARNEXIT_SEARCH_ONLY"] != nil
            && name != "project-search"
          {
            return
          }
          if ProcessInfo.processInfo.environment["HARNEXIT_CONTROLS_ONLY"] != nil
            && ![
              "projects", "library", "repo-connect", "context-detail", "servers", "settings",
              "trash", "share",
            ].contains(name)
          {
            return
          }
          if ProcessInfo.processInfo.environment["HARNEXIT_TEMPLATES_ONLY"] != nil
            && ![
              "specialists", "templates", "context", "context-detail", "share", "access",
              "loaded-agent",
            ]
            .contains(name)
          {
            return
          }
          if ProcessInfo.processInfo.environment["HARNEXIT_FLOWS_ONLY"] != nil
            && ![
              "first-project", "empty-projects", "servers", "first-server", "json", "projects",
              "project-editor", "library", "empty-library", "repo", "repo-connect", "repo-first",
              "repo-detail",
            ].contains(name)
          {
            return
          }
          let view = NSHostingView(
            rootView:
              content
              .environment(\.panelOverride, panel)
              .font(display.font(.body)).environment(\.display, display)
              .environmentObject(model).environment(\.colorScheme, dark ? .dark : .light))
          let size =
            sheet
            ? view.fittingSize
            : NSSize(width: panel.dimensions.width + 220, height: panel.dimensions.height)
          let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
            backing: .buffered, defer: false)
          window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
          window.contentView = view
          window.displayIfNeeded()
          try await Task.sleep(for: .milliseconds(name == "import" ? 600 : 100))
          view.layoutSubtreeIfNeeded()
          // The system composites the sidebar separately, so capture it on its own.
          var bounds = view.bounds
          if [
            "harnesses", "library", "projects", "home", "welcome", "context", "trash", "team",
            "repo",
            "repo-connect", "empty-library", "repo-first",
          ]
          .contains(
            name)
          {
            bounds.origin.x = 208 * display.sheetScale + 10
            bounds.size.width -= bounds.origin.x
          }
          let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: bounds))
          view.cacheDisplay(in: bounds, to: bitmap)
          let png = try #require(bitmap.representation(using: .png, properties: [:]))
          try png.write(to: output.appendingPathComponent("\(name)-\(suffix).png"))
        }
        if repairsOnly {
          if panel == .medium {
            try await render("repairs", RepairsView(), sheet: true, model: live)
          }
          continue
        }
        if ProcessInfo.processInfo.environment["HARNEXIT_ADD_ONLY"] != nil {
          if panel == .medium {
            try await render("library-actions", Workspace(section: .library), model: live)
            try await render(
              "add", ImportSheet(home: home, route: .sources(nil), navigate: { _ in }), sheet: true,
              model: live)
            try await render(
              "import", ImportSheet(home: home, route: .folder(fixture), navigate: { _ in }),
              sheet: true, model: live)
          }
          continue
        }
        try await render(
          "servers",
          MCPView(
            name: "microsoft-learn", endpoint: "https://learn.microsoft.com/api/mcp",
            files: ServerFile.discover(home), selectedPath: ".mcp.json",
            selectedName: "microsoft-learn"
          ).scaledControls().workspaceSurface(), model: live)
        if ProcessInfo.processInfo.environment["HARNEXIT_MCP_ONLY"] != nil {
          let source = try #require(ServerFile.discover(home).first { $0.id == ".mcp.json" })
          let plan = try MCPSync(home: home, file: source, name: "microsoft-learn")
          try await render(
            "mcp-sync", MCPSyncSheet(plan: plan, refresh: {}), sheet: true, model: live)
          continue
        }
        if panel == .large && scale == 1 {
          try await render(
            "first-project", Workspace(section: .projects).frame(width: 1512, height: 892),
            sheet: true, model: firstProject)
        }
        try await render("empty-projects", Workspace(section: .projects), model: firstProject)
        try await render(
          "first-server", MCPView(loaded: true).scaledControls().workspaceSurface(), model: live)
        try await render(
          "templates", TemplateBrowser(kind: .instructions, home: home), sheet: true, model: live)
        try await render(
          "specialists", TemplateBrowser(kind: .subagents, home: home), sheet: true, model: live)
        try await render(
          "access", TemplateBrowser(kind: .subagents, home: home, step: 3, limited: true),
          sheet: true, model: live)
        if panel == .medium {
          try await render("welcome", Workspace(), model: welcome)
          try await render("doctor", DoctorView(), model: live)
          try await render(
            "commands", WorkspaceToolSheet(tool: .commands, navigate: { _ in }), sheet: true,
            model: live)
          try await render("home", Workspace())
        }
        do {
          let agent = try #require(live.context?.items.first { $0.kind == .subagents })
          try await render(
            "context", Workspace(section: .context(.subagents)).environmentObject(live), model: live
          )
          try await render(
            "context-detail",
            ContextView(kind: .subagents, selection: agent.id).scaledControls().workspaceSurface(),
            model: live)
          try await render(
            "loaded-agent",
            ContextDetail(item: agent, text: try contextPreview(home: home, item: agent))
              .scaledControls().workspaceSurface(), model: live)
          let target = ContextShare.targets(for: agent, userScope: false)[0]
          try await render(
            "share",
            ShareReviewView(plan: try ContextShare.plan(home: home, item: agent, target: target))
              .background(Palette.workspace),
            sheet: true)
        }
        try await render("harnesses", Workspace(section: .harnesses))
        try await render(
          "sidebar",
          WorkspaceSidebar(section: .constant(.harnesses))
            .frame(width: 208 * display.sheetScale, height: 700), sheet: true)
        try await render("import", ReviewView(review: Review(plans: [source])), sheet: true)
        try await render("sync", ReviewView(review: Review(plans: [sync])), sheet: true)
        for target in [MCPTarget.claude, .codex] {
          try await render(
            target == .claude ? "json" : "toml",
            MCPView(
              harness: target, name: "docs", endpoint: "https://example.org/mcp",
              files: ServerFile.discover(home), editing: true
            )
            .scaledControls().workspaceSurface(), model: live)
        }
        try await render("empty-library", Workspace(section: .library), model: emptyLibrary)
        try await render("repo-first", Workspace(section: .repo), model: firstCommit)
        try await render("library", Workspace(section: .library), model: live)
        try await render("projects", Workspace(section: .projects), model: live)
        try await render(
          "project-search",
          WorkspaceSearch(query: .constant("review"), open: { _ in }).scaledControls()
            .workspaceSurface(), model: live)
        try await render(
          "project-editor",
          ProjectEditor(project: ProjectDraft(), assets: model.library?.assets ?? [], names: []) {},
          sheet: true)
        try await render("trash", Workspace(section: .trash))
        try await render("team", Workspace(section: .team))
        try await render("repo", Workspace(section: .repo), model: team)
        try await render(
          "repo-detail",
          RepoView(openClone: {}, selection: "file:.claude/settings.json")
            .frame(width: 1000, height: 640).workspaceSurface(), sheet: true, model: team)
        try await render("repo-connect", Workspace(section: .repo), model: unconnected)
        try await render(
          "diff",
          DiffText(
            text: try TeamRepo.diff(clone, path: ".claude/settings.json", incoming: false).text
          )
          .frame(width: 760).padding().workspaceSurface(), sheet: true, model: team)
        try await render(
          "repo-share", RepoShareSheet(repo: try #require(team.repo)), sheet: true, model: team)
        try await render(
          "clone", CloneSheet(address: "https://github.com/team/monitoring.git"), sheet: true)
        team.fileProblem = "Line 3 of config.toml: close the string with \" on the same line."
        try await render(
          "editor",
          FileEditorView(
            item: FileEditor(
              path: ".codex/config.toml", before: "",
              text: "model = \"gpt-5\"\n[mcp_servers.docs]\n")
          ),
          sheet: true, model: team)
        team.fileProblem = nil
        try await render("settings", SettingsView(), sheet: true)
        try await render(
          "settings-sidebar", SidebarSettings().frame(width: 540, height: 900), sheet: true)
      }
    }
  }
}
