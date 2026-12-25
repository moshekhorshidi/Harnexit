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
        successMessage: "Temporary demo. Open Doctor to inspect two copies of the review skill.")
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

struct WorkspaceToolSheet: View {
  @EnvironmentObject var model: Model
  let tool: WorkspaceTool
  let navigate: (SectionID) -> Void
  @ViewState private var query = ""
  @FocusState private var focused: Bool
  var matches: [SectionID] {
    ([SectionID.home] + SectionID.workspace + ContextKind.allCases.map(SectionID.context) + [
      .link(.documentation)
    ]).filter {
      query.isEmpty || $0.title.matchesSearch(query)
    }
  }
  func jump(_ item: SectionID) {
    model.tool = nil
    if case .link(let link) = item { link.open() } else { navigate(item) }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(tool.rawValue).scaledFont(.title2, weight: .bold)
        Spacer()
        Button("Done") { model.tool = nil }.keyboardShortcut(.cancelAction)
      }
      switch tool {
      case .commands:
        TextField("Go to a page or find an action", text: $query).workspaceField().focused($focused)
          .onSubmit {
            if let item = matches.first {
              jump(item)
            } else if "Refresh workspace".matchesSearch(query) && model.home != nil {
              model.tool = nil
              model.refresh()
            } else if "Try demo workspace".matchesSearch(query) {
              model.tool = nil
              model.tryDemo()
            }
          }.onAppear { focused = true }
        ScrollView {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(matches, id: \.self) { item in
              Button {
                jump(item)
              } label: {
                Label(item.title, systemImage: item.icon).frame(
                  maxWidth: .infinity, alignment: .leading)
              }
            }
            if query.isEmpty || "Refresh workspace".matchesSearch(query) {
              Button("Refresh workspace") {
                model.tool = nil
                model.refresh()
              }.disabled(model.home == nil)
            }
            if query.isEmpty || "Try demo workspace".matchesSearch(query) {
              Button("Try demo workspace") {
                model.tool = nil
                model.tryDemo()
              }
            }
            if matches.isEmpty && !"Try demo workspace".matchesSearch(query)
              && !"Refresh workspace".matchesSearch(query)
            {
              Text("No matching commands.")
            }
          }
        }.frame(height: 320)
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
          "Review managed settings and permission hints in Workspace Doctor.",
          systemImage: "stethoscope")
        Label(
          "Find nested project instructions in Context.",
          systemImage: "folder")
        Label(
          "Cancel Git transfers in Activity. Check for LFS and hook warnings before sharing.",
          systemImage: "arrow.up.arrow.down")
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
            ProgressView("Checking workspace files")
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
