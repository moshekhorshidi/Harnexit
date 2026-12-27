import AppKit
import HarnexitKit
import SwiftUI

@MainActor final class QuitGuard: NSObject, NSApplicationDelegate {
  weak var model: Model?
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let model else { return .terminateNow }
    if model.busy {
      let alert = NSAlert()
      alert.messageText =
        model.cancellable == nil
        ? "Wait for the workspace operation to finish before quitting."
        : "Cancel the Git operation in the status bar, or wait for it to finish, before quitting."
      alert.runModal()
      return .terminateCancel
    }
    guard model.allowDiscard() else { return .terminateCancel }
    if let session = model.repairSession {
      let alert = NSAlert()
      alert.messageText = "End the repair session and quit?"
      alert.informativeText =
        "Temporary copies and session undo will be removed. Applied files and backups remain."
      alert.addButton(withTitle: "Cancel")
      alert.addButton(withTitle: "End session and quit")
      guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
      do { try session.discard() } catch {
        let warning = NSAlert()
        warning.messageText = "Some staged files could not be removed."
        warning.informativeText = error.localizedDescription
        warning.addButton(withTitle: "Show in Finder")
        warning.addButton(withTitle: "Quit and keep folder")
        if warning.runModal() == .alertFirstButtonReturn {
          NSWorkspace.shared.activateFileViewerSelecting([session.folder])
          return .terminateCancel
        }
      }
    }
    model.cancelFetch()
    return .terminateNow
  }
}

enum WorkspaceTool: String, Identifiable {
  case commands = "Command palette"
  case shortcuts = "Keyboard shortcuts"
  case activity = "Activity"
  case changes = "What’s new"
  var id: String { rawValue }
}

extension Model {
  static let lastKey = "workspace.lastFolder"
  static let resumeKey = "workspace.resume"
  func allowDiscard() -> Bool {
    guard dirtyEditor || dirtyServer else { return true }
    let alert = NSAlert()
    alert.messageText = "Discard unsaved changes?"
    alert.informativeText = "Your edits have not been saved."
    alert.addButton(withTitle: "Keep editing")
    alert.addButton(withTitle: "Discard changes")
    return alert.runModal() == .alertSecondButtonReturn
  }
  func startSession() {
    guard AppInfo.isInstalledApp, !started else { return }
    started = true
    restoreSession(defaults: .standard)
  }
  func restoreSession(defaults: UserDefaults) {
    let old = defaults.string(forKey: "workspace.seenVersion")
    defaults.set(AppInfo.version, forKey: "workspace.seenVersion")
    if let old, old != AppInfo.version { tool = .changes }
    guard defaults.bool(forKey: Self.resumeKey), let path = defaults.string(forKey: Self.lastKey)
    else { return }
    let url = URL(fileURLWithPath: path, isDirectory: true)
    guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
      message = "The previous workspace is unavailable. Choose a folder to continue."
      return
    }
    openWithoutGit(TrustRequest(url: url, message: "Reopened without Git Sync.", share: false))
  }
  func tryDemo() {
    guard !busy else { return }
    run {
      try Self.createDemo()
    } done: { url in
      self.demo = url
      self.open(
        url,
        successMessage:
          "Temporary demo. Open Workspace Health to inspect two copies of the review skill.")
    }
  }
  nonisolated static func createDemo() throws -> URL {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Harnexit Demo " + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: base, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let skill =
      "---\nname: review\ndescription: Review changes\n---\n# Review\n\nCheck tests, accessibility and documentation before sharing a change.\n"
    for (path, text) in [
      "AGENTS.md": "# Team guide\n\nRun tests before opening a pull request.\n",
      ".agents/skills/review/SKILL.md": skill,
      ".claude/skills/review/SKILL.md": skill + "\nInclude a brief summary.\n",
      ".mcp.json": "{\"mcpServers\":{\"docs\":{\"url\":\"https://example.invalid/mcp\"}}}\n",
    ] {
      let file = base.appendingPathComponent(path)
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(text.utf8).write(to: file, options: .withoutOverwriting)
    }
    return base
  }
  func handleDrop(_ urls: [URL]) -> Bool {
    guard !busy, urls.count == 1, let url = urls.first, url.isFileURL,
      let attributes = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
      attributes.isSymbolicLink != true
    else { return false }
    let isManifest = url.lastPathComponent == "SKILL.md"
    guard attributes.isDirectory == true || isManifest else { return false }
    let folder = isManifest ? url.deletingLastPathComponent() : url
    if let home {
      for row in installations {
        if let skill = row.skills.first(where: {
          !$0.linked
            && home.appendingPathComponent($0.id).standardizedFileURL.path
              == folder.standardizedFileURL.path
        }) {
          plan([skill.name], row.harness, false, source: skill.root)
          return true
        }
      }
    }
    if isManifest
      || FileManager.default.fileExists(atPath: folder.appendingPathComponent("SKILL.md").path)
    {
      error =
        "Open the workspace containing this skill first. Drop an installed skill from a recognized harness folder to review its import."
      return true
    }
    open(folder)
    return true
  }
}

enum PaletteCommand: Hashable {
  case page(SectionID)
  case refresh, demo

  var title: String {
    switch self {
    case .page(let item): item.title
    case .refresh: "Refresh workspace"
    case .demo: "Try demo workspace"
    }
  }
  var icon: String {
    switch self {
    case .page(let item): item.icon
    case .refresh: "arrow.clockwise"
    case .demo: "play.circle"
    }
  }
  static func filtered(_ query: String, canRefresh: Bool, busy: Bool) -> [Self] {
    let pages =
      [SectionID.home] + SectionID.workspace + ContextKind.allCases.map(SectionID.context) + [
        .link(.documentation)
      ]
    var commands = pages.map(Self.page)
    if canRefresh && !busy { commands.append(.refresh) }
    if !busy { commands.append(.demo) }
    return commands.filter { command in
      query.isEmpty || command.title.matchesSearch(query)
        || (command == .page(.doctor)
          && ["Doctor", "Audit", "Diagnostics"].contains { $0.matchesSearch(query) })
    }
  }
  static func next(in items: [Self], current: Self?, down: Bool) -> Self? {
    guard let current, let i = items.firstIndex(of: current) else { return items.first }
    return items[min(items.count - 1, max(0, i + (down ? 1 : -1)))]
  }
}

struct WorkspaceToolSheet: View {
  @EnvironmentObject var model: Model
  let tool: WorkspaceTool
  let navigate: (SectionID) -> Void
  @ViewState private var query = ""
  @FocusState private var focused: Bool
  @ViewState private var selection: PaletteCommand?
  var matches: [PaletteCommand] {
    PaletteCommand.filtered(query, canRefresh: model.home != nil && !model.busy, busy: model.busy)
  }

  func runCommand(_ command: PaletteCommand) {
    model.tool = nil
    switch command {
    case .page(.link(let link)): link.open()
    case .page(let item): navigate(item)
    case .refresh: model.refresh()
    case .demo: model.tryDemo()
    }
  }

  func selectedCommand(in items: [PaletteCommand]) -> PaletteCommand? {
    selection.flatMap { items.contains($0) ? $0 : nil } ?? items.first
  }

  var commandList: some View {
    let items = matches
    let current = selectedCommand(in: items)
    return ScrollViewReader { proxy in
      VStack(alignment: .leading, spacing: 10) {
        TextField("Go to a page or find an action", text: $query).workspaceField().focused($focused)
          .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else {
              return .ignored
            }
            selection = PaletteCommand.next(
              in: items, current: selectedCommand(in: items), down: press.key == .downArrow)
            if let selection { proxy.scrollTo(selection) }
            return .handled
          }
          .onSubmit { if let command = selectedCommand(in: matches) { runCommand(command) } }
          .onAppear { focused = true }
        ScrollView {
          VStack(alignment: .leading, spacing: 2) {
            if items.isEmpty { Text("No matching commands.").foregroundStyle(Palette.detail) }
            ForEach(items, id: \.self) { item in
              WorkspaceChoice(
                selected: item == current, icon: item.icon, action: { runCommand(item) }
              ) {
                Text(item.title)
                Spacer()
                if item == current { Image(systemName: "return").accessibilityHidden(true) }
              }.id(item)
            }
          }.padding(.trailing, 8)
        }.frame(height: 320)
          .onChange(of: query) { _, _ in
            selection = nil
            if let first = items.first { proxy.scrollTo(first, anchor: .top) }
          }
        Text("↑ ↓  Navigate     Return  Open     Esc  Close").scaledFont(.caption).foregroundStyle(
          Palette.detail)
      }
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(tool.rawValue).scaledFont(.title2, weight: .bold)
        Spacer()
        Button("Done") { model.tool = nil }.keyboardShortcut(.cancelAction)
      }
      switch tool {
      case .commands: commandList
      case .shortcuts:
        ForEach(
          [
            "Command palette|⌘K", "Search files|⇧⌘F", "Refresh|⌘R", "Save in editor|⌘S",
            "Settings|⌘,", "Close dialog|Esc",
          ], id: \.self
        ) { line in
          let fields = line.components(separatedBy: "|")
          LabeledContent(fields[0], value: fields[1])
        }
      case .changes:
        Text("Harnexit " + AppInfo.version).bold()
        Label(
          "Choose an HTTPS server in MCP servers, then select Sync to…", systemImage: "server.rack")
        Label(
          "Open an MCP configuration directly or reveal it in Finder.",
          systemImage: "doc.on.doc")
        Label(
          "Restore removed MCP servers from Trash → Manage → Restore.",
          systemImage: "arrow.uturn.backward")
      case .activity:
        if model.busy {
          HStack {
            ProgressView(model.currentOperation)
            if model.cancellable != nil {
              Button(model.cancelRequested ? "Cancelling…" : "Cancel") { model.cancelOperation() }
                .disabled(model.cancelRequested)
            }
          }
        }
        if let scan = model.doctorTask {
          HStack {
            ProgressView("Checking workspace health")
            Button("Cancel scan") { scan.cancel() }
          }
        }
        if model.fetching {
          HStack {
            ProgressView("Checking Git updates")
            Button("Cancel fetch") { model.cancelFetch() }
          }
        }
        if model.checkingForUpdates { ProgressView("Checking for a new version") }
        if !model.busy && !model.fetching && !model.checkingForUpdates && model.doctorTask == nil {
          Label("No pending workspace operations", systemImage: "checkmark.circle")
        }
        if let issue = model.repoProblem { Text(issue).foregroundStyle(Palette.warningInk) }
        if !model.message.isEmpty { Text(model.message) }
        ForEach(Array(model.activity.enumerated()), id: \.offset) { _, entry in
          Text(entry).scaledFont(.callout)
        }
        if let home = model.home {
          ActionRow {
            Button("Refresh") {
              model.tool = nil
              model.refresh()
            }.disabled(model.busy)
            if model.repoProblem != nil && model.repo?.remote != nil {
              Button("Retry fetch") { model.fetchTeam() }.disabled(model.fetching || model.busy)
            }
            Button("Open in Finder") { NSWorkspace.shared.open(home) }
          }
        }
      }
    }.padding(24).frame(width: 490).workspaceSurface()
  }
}
