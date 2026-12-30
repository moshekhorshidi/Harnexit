import AppKit
import HarnexitKit
import SwiftUI

// Use the property-wrapper form with Command Line Tools SDKs as well as Xcode.
typealias ViewState<Value> = State<Value>

@main struct HarnexitApp: App {
  @NSApplicationDelegateAdaptor(QuitGuard.self) private var quitGuard
  @StateObject var model = Model()
  var body: some Scene {
    Window("Harnexit", id: "workspace") {
      // Tall enough to show all of Home without scrolling at the default text size.
      Workspace().onAppear { quitGuard.model = model }.environmentObject(model).frame(
        minWidth: 820, minHeight: 660
      )
      .displaySettings()
    }.defaultSize(width: 1120, height: 780)
      .commands {
        TextSizeCommands()
        CommandGroup(after: .appInfo) {
          Button("Check for Updates…") { model.checkForUpdates() }
        }
        CommandGroup(replacing: .help) {
          Button("Keyboard Shortcuts") { model.tool = .shortcuts }
          Button("What’s New") { model.tool = .changes }
          Button("Harnexit Documentation") { AboutLink.documentation.open() }
          if let guide = AboutLink.offlineGuide {
            Button("Offline Guide") { NSWorkspace.shared.open(guide) }
          }
          Link("Release Notes", destination: UpdateCheck.releasesPage)
          Link("Contribute to Harnexit", destination: UpdateCheck.contributing)
        }
      }
    Settings {
      SettingsView().displaySettings().environmentObject(model)
    }
  }
}

enum SectionID: Hashable, Sendable {
  case home, doctor, search, harnesses, library, projects, mcp, repo, trash, team
  case context(ContextKind)
  /// Opens a web page; never selected.
  case link(AboutLink)
  static let workspace: [SectionID] = [
    .doctor, .harnesses, .library, .projects, .mcp, .repo, .search, .trash,
  ]
  static let about: [SectionID] = AboutLink.allCases.map(SectionID.link) + [.team]
  var title: String {
    switch self {
    case .doctor: return "Workspace Health"
    case .search: return "Search"
    case .home: return "Home"
    case .harnesses: return "Harnesses"
    case .library: return "Skill library"
    case .projects: return "Projects"
    case .mcp: return "MCP servers"
    case .repo: return "Harnexit Git Sync"
    case .trash: return "Trash"
    case .team: return "Team Harnexit"
    case .context(let kind): return kind.title
    case .link(let link): return link.title
    }
  }
  var workspacePrompt: String? {
    switch self {
    case .doctor: return "Open a workspace to check skills, instructions and configuration files."
    case .search:
      return "Open a workspace to find agent files by name or path and choose where to open them."
    case .home, .team, .repo, .link: return nil
    case .harnesses: return "Open a workspace to see which skills each harness can use."
    case .library:
      return "Open a workspace to import skills, review versions and manage installed copies."
    case .projects:
      return "Open a workspace to create projects, group skills and sync them to a harness."
    case .mcp: return "Open a workspace to inspect and configure MCP servers."
    case .trash: return "Open a workspace to restore skills and MCP servers."
    case .context(let kind): return kind.summary + " Open a workspace to view these files."
    }
  }
  var icon: String {
    switch self {
    case .doctor: return "heart.text.square"
    case .search: return "magnifyingglass"
    case .home: return "house"
    case .harnesses: return "square.stack.3d.up"
    case .library: return "books.vertical"
    case .projects: return "folder"
    case .mcp: return "point.3.connected.trianglepath.dotted"
    case .repo: return "arrow.triangle.pull"
    case .trash: return "trash"
    case .team: return "person.2"
    case .context(let kind): return kind.icon
    case .link(let link): return link.icon
    }
  }
}
@MainActor func folder(title: String) -> URL? {
  let picker = NSOpenPanel()
  picker.canChooseFiles = false
  picker.canChooseDirectories = true
  picker.allowsMultipleSelection = false
  picker.prompt = title
  return picker.runModal() == .OK ? picker.url : nil
}

struct Workspace: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  @ViewState var section: SectionID? = .home
  @ViewState private var fileTarget: ProjectFile.Target?
  @ViewState private var searchFocus = 0
  @ViewState private var fileQuery = ""
  func openFile(_ target: ProjectFile.Target) {
    if case .context = target { model.contextTool = nil }
    fileTarget = target
    section = target.tab
  }
  @AppStorage(AppInfo.automaticUpdatesKey) var automaticUpdates = true

  var body: some View {
    NavigationSplitView {
      WorkspaceSidebar(
        section: Binding(
          get: { section }, set: { if $0 == section || model.allowDiscard() { section = $0 } })
      )
    } detail: {
      VStack(alignment: .leading, spacing: 0) {
        let destination = section ?? .home
        if model.home == nil, let prompt = destination.workspacePrompt {
          WorkspaceStart(destination: destination, prompt: prompt, open: choose)
        } else {
          Group {
            switch destination {
            case .home, .link: HomeView(section: $section, open: choose)
            case .doctor: DoctorView()
            case .team: TeamView()
            case .harnesses:
              if case .harness(let harness, let path) = fileTarget {
                HarnessesView(harness: harness, path: path, navigate: { section = $0 })
              } else {
                HarnessesView(navigate: { section = $0 })
              }
            case .library:
              if case .library(let id, let archived) = fileTarget {
                LibraryView(
                  choice: id, archived: archived,
                  importSkill: { section = .harnesses }, projects: { section = .projects })
              } else {
                LibraryView(
                  importSkill: { section = .harnesses }, projects: { section = .projects })
              }
            case .projects: ProjectsView { section = .harnesses }
            case .search:
              WorkspaceSearch(query: $fileQuery, focusRequest: searchFocus, open: openFile)
            case .mcp:
              if case .server(let path, let key) = fileTarget {
                MCPView(initialServer: (path, key))
              } else {
                MCPView().id(model.newServerRequest)
              }
            case .repo:
              if case .git(let id) = fileTarget {
                RepoView(openClone: openClone, selection: id)
              } else {
                RepoView(openClone: openClone)
              }
            case .trash: TrashView()
            case .context(let kind):
              if case .context(let targetKind, let id) = fileTarget, kind == targetKind {
                ContextView(kind: kind, selection: id).id(kind)
              } else {
                ContextView(kind: kind).id(kind)
              }
            }
          }.id(model.home)
        }
        if !model.message.isEmpty || model.busy {
          Divider()
          HStack {
            if model.busy {
              ProgressView().controlSize(.small)
              Text(model.cancelRequested ? "Cancelling…" : "Working…")
              if model.cancellable != nil {
                Button("Cancel") { model.cancelOperation() }
                  .disabled(model.cancelRequested)
                  .help("Stops the download or upload. Local steps that already started finish.")
              }
            } else {
              Text(model.message).textSelection(.enabled)
              if let item = model.undoTrash {
                Button("Undo") { model.restoreFromTrash(item) }
                Button("Show Trash") { if model.allowDiscard() { section = .trash } }
              }
            }
          }.scaledFont(.callout).padding(10)
        }
      }
      .scaledControls().workspaceSurface()
      // Any text can be selected and copied with ⌘C.
      .textSelection(.enabled)
      .navigationTitle(
        model.home == nil && (section ?? .home) == .home ? "Harnexit" : (section ?? .home).title
      )
      // The open folder, shown under the title on every page.
      .navigationSubtitle(
        model.home.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? ""
      )
      .toolbar {
        if model.home != nil {
          AddMenu { tab in
            fileTarget = nil
            section = tab
          }
        }
        Button {
          model.tool = .commands
        } label: {
          Label("Commands", systemImage: "command")
        }.keyboardShortcut("k").help("Command palette (⌘K)")
        if model.home != nil {
          HealthToolbarButton {
            if model.allowDiscard() { section = .doctor }
          }
        }
        Button {
          model.tool = .activity
        } label: {
          Label(
            "Activity",
            systemImage: model.fetching || model.busy ? "hourglass" : "waveform.path.ecg")
        }.help("Activity")
        Group {
          Button {
            guard model.allowDiscard() else { return }
            section = .search
            searchFocus += 1
          } label: {
            Label("Search workspace", systemImage: SectionID.search.icon)
          }.help("Search workspace files (⇧⌘F)").keyboardShortcut(
            "f", modifiers: [.command, .shift])
          Menu {
            if !model.repos.isEmpty {
              Section("Team repositories") {
                ForEach(model.repos, id: \.self) { path in
                  Button {
                    model.open(URL(fileURLWithPath: path))
                    if !model.dirtyServer { section = .repo }
                  } label: {
                    Text((path as NSString).lastPathComponent)
                    Text((path as NSString).abbreviatingWithTildeInPath)
                  }
                }
              }
            }
            Button("Open a clone…") { openClone() }
            Button("Clone from URL…") { if model.allowDiscard() { model.cloning = true } }
            if let path = model.home?.standardizedFileURL.path, model.repos.contains(path) {
              Divider()
              Button("Remove This Repository from the List") { model.forget(path) }
            }
          } label: {
            Label("Team repositories", systemImage: SectionID.repo.icon)
          }.help("Switch between team repositories, or open or clone one.")
          if let home = model.home {
            Menu {
              Button("Export library backup…") {
                guard let dest = folder(title: "Export backup here") else { return }
                model.run({ try Library(home: home).backup(to: dest) }) {
                  model.message = "Exported " + $0
                }
              }
              Button("Restore library backup…") {
                guard let src = folder(title: "Restore this backup") else { return }
                model.run({ try Library(home: home).restoreBackup(from: src) }) {
                  model.message = "Library and projects restored."
                  model.refresh()
                }
              }.disabled(model.library?.assets.isEmpty == false)
            } label: {
              Label("Library backups", systemImage: "externaldrive")
            }
            Button {
              choose()
            } label: {
              Label("Change workspace", systemImage: "folder")
            }
            Button {
              model.refresh()
            } label: {
              Label("Refresh", systemImage: "arrow.clockwise")
            }.keyboardShortcut("r")
          }
        }.disabled(model.busy)
      }
    }
    .task(id: model.contextVersion) { await model.scanHealth() }
    .dropDestination(for: URL.self) { urls, _ in model.handleDrop(urls) }
    .sheet(item: $model.adding) { route in
      if let home = model.home {
        if case .template(let kind) = route {
          TemplateBrowser(kind: kind, home: home)
        } else {
          ImportSheet(home: home, route: route) { tab in
            fileTarget = nil
            model.contextTool = nil
            section = tab
          }
        }
      }
    }
    .sheet(item: $model.tool) { tool in
      WorkspaceToolSheet(tool: tool) { item in
        if item == section || model.allowDiscard() { section = item }
      }
    }
    .onChange(of: section) { _, tab in if tab != fileTarget?.tab { fileTarget = nil } }
    .onChange(of: model.home) { _, _ in
      fileTarget = nil
      fileQuery = ""

    }
    .alert(
      "Trust this Git repository?",
      isPresented: Binding(
        get: { model.trustRequest != nil }, set: { if !$0 { model.trustRequest = nil } }),
      presenting: model.trustRequest
    ) { request in
      Button("Cancel", role: .cancel) {}
      Button("Open without Git Sync") { model.openWithoutGit(request) }
      Button("Trust and open") { model.trust(request) }
    } message: { request in
      Text(
        request.url.path
          + "\n\nOnly open repositories from a trusted source. Git Sync reads local Git settings and automatically fetches remote changes using your Git sign-in. Trust lasts until you change workspaces or quit. Opening without Git Sync leaves Git settings untouched. Keep the local library out of source control."
      )
    }
    .sheet(item: $model.review) { review in ReviewView(review: review).textSelection(.enabled) }
    .sheet(item: $model.editor) { editor in
      DocumentEditor(
        title: editor.name, subtitle: "SKILL.md",
        note:
          "Changing name also renames tracked folders, including imported originals. Sync other edits separately.",
        action: "Save revision", original: editor.text, cancel: { model.editor = nil },
        save: { model.save(editor, text: $0) })
    }
    .sheet(item: $model.sharePlan) { plan in
      ShareReviewView(plan: plan).textSelection(.enabled)
    }
    .sheet(item: $model.fileEditor) { item in FileEditorView(item: item) }
    .sheet(isPresented: $model.sharingWithTeam) {
      if let repo = model.repo { RepoShareSheet(repo: repo).textSelection(.enabled) }
    }
    .sheet(isPresented: $model.cloning) { CloneSheet() }
    .onChange(of: model.cloning) { _, open in if open { section = .repo } }
    .task {
      model.startSession()
      if automaticUpdates && AppInfo.isInstalledApp { model.checkForCriticalUpdates() }
    }
    .alert(
      "Harnexit",
      isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
    ) {
      Button("OK") {
        model.error = nil
        model.retryFolder = nil
      }
      if let failed = model.retryFolder {
        Button("Retry opening folder") { model.open(failed) }
      }
      if let home = model.home {
        Button("Refresh workspace") { model.refresh() }
        Button("Open workspace in Finder") { NSWorkspace.shared.open(home) }
      }
    } message: {
      Text(model.error ?? "")
    }
  }
  func choose() { if let url = folder(title: "Open workspace") { model.open(url) } }
  func openClone() {
    guard let url = folder(title: "Open clone") else { return }
    model.openClone(url)
    if !model.dirtyServer { section = .repo }
  }
}

struct ReviewView: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  let review: Review
  @ViewState private var confirmOverlap = false
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(
        !review.issues.isEmpty || review.plans.first?.deploying == true
          ? "Review sync" : "Import skill"
      )
      .scaledFont(.title, weight: .bold)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(review.issues, id: \.self) { problem in
            Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(
              Palette.warningInk)
          }
          ForEach(review.plans, id: \.name) { plan in
            Text(plan.name).scaledFont(.headline)
            if let summary = plan.summary { Text(summary).foregroundStyle(Palette.detail) }
            let path = [model.home?.path ?? "", plan.root.rawValue, "skills", plan.name].joined(
              separator: "/")
            if plan.deploying && plan.notice == nil {
              Text(
                "Visible to "
                  + model.installations.filter { $0.roots.contains(plan.root) }.map(
                    \.harness.rawValue
                  )
                  .joined(separator: ", ")
              ).scaledFont(.caption)
            }
            if plan.deploying {
              Text(path).font(display.pathFont)
            } else {
              LabeledContent("Source", value: plan.harness.rawValue)
              LabeledContent("Destination", value: "Skill Library")
            }
            if let warning = plan.overlapWarning {
              Text("Duplicate copy requires confirmation").scaledFont(.headline)
              Label(warning, systemImage: "exclamationmark.triangle")
                .foregroundStyle(Palette.warningInk)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.warning, in: RoundedRectangle(cornerRadius: 8))
            }
            if let notice = plan.notice {
              Text("Already available · " + notice)
            } else {
              Text(
                plan.previous == nil
                  ? plan.deploying ? "New installation" : "New skill"
                  : plan.previous == plan.digest
                    ? "Already up to date" : "Update existing copy \(plan.previous!.prefix(10))"
              )
            }
            if plan.notice == nil {
              LabeledContent("Contents", value: plural(plan.files.count, "file"))
              ForEach(plan.changes.filter { !$0.hasPrefix("Add") }, id: \.self) { change in
                Label(change, systemImage: "exclamationmark.triangle").foregroundStyle(
                  Palette.warningInk)
              }
              DocumentDisclosure(text: plan.textChanges["SKILL.md"])
              let other = plan.files.filter { $0 != "SKILL.md" }
              if !other.isEmpty {
                let counts = Dictionary(grouping: other) { path in
                  switch path.split(separator: "/").first {
                  case "scripts": return "script"
                  case "references": return "reference"
                  case "templates": return "template"
                  case "assets": return "asset"
                  default: return "other file"
                  }
                }
                Text(
                  counts.keys.sorted().map { plural(counts[$0]?.count ?? 0, $0) }.joined(
                    separator: " · ")
                ).scaledFont(.caption)
                DisclosureGroup("Supporting files (\(other.count))") {
                  ForEach(other, id: \.self) { file in
                    if let text = plan.textChanges[file] {
                      DisclosureGroup(file) { Text(text).codePreview() }
                    } else {
                      Text(file)
                    }
                  }
                }
              }
            }
            Divider()
          }
        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
      }
      let needsConfirmation = review.plans.contains { $0.overlapWarning != nil }
      if needsConfirmation {
        Toggle("I understand that these copies can change independently", isOn: $confirmOverlap)
      }
      HStack {
        Spacer()
        Button("Cancel") { model.review = nil }.keyboardShortcut(.cancelAction)
        Button {
          model.apply(review.plans, confirmOverlap: confirmOverlap)
        } label: {
          Text(
            needsConfirmation
              ? "Create additional copy"
              : review.plans.first?.deploying == true ? "Sync" : "Import skill"
          ).scaledFont(.body)
        }.buttonStyle(HarnexitButtonStyle(primary: true))
          .disabled(
            !review.issues.isEmpty || review.plans.isEmpty || (needsConfirmation && !confirmOverlap)
          )
      }
    }.padding(24).workspaceSheet()
  }
}

/// A confirmation for a library change. `undoable` decides whether the
/// confirm button is styled as destructive.
struct LibraryOperation: Identifiable {
  let id = UUID()
  let title: String
  let detail: String
  let confirm: String
  let undoable: Bool
  var offerBackup = false
  let action: () -> Void
}

struct TrashView: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  @ViewState var deleting: TrashedSkill?
  @ViewState var emptying = false
  @ViewState var serverAction: TrashedServer?
  @ViewState var restoringServer = false
  var body: some View {
    let items = (model.library?.trash ?? []).sorted { $0.removedAt > $1.removedAt }
    let servers = model.library?.serverTrash ?? []
    if items.isEmpty && servers.isEmpty {
      ContentUnavailableView(
        "Trash is empty", systemImage: "trash",
        description: Text(
          "Removed skills and MCP servers appear here."
        )
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top) {
          Text(
            "Restore a skill with its history or return an MCP server to its configuration file."
          ).scaledFont(.callout).foregroundStyle(Palette.detail)
          Spacer()
          Button("Empty Trash…", role: .destructive) { emptying = true }
        }.padding()
        List {
          ForEach(servers.sorted { $0.removedAt > $1.removedAt }) { server in
            HStack {
              VStack(alignment: .leading, spacing: 4) {
                Label(server.name, systemImage: "server.rack").scaledFont(.headline)
                Text("MCP server · " + server.path).scaledFont(.caption).foregroundStyle(
                  Palette.detail)
              }
              Spacer()
              Menu {
                Button("Restore…") {
                  restoringServer = true
                  serverAction = server
                }
                Button("Remove from Trash…", role: .destructive) {
                  restoringServer = false
                  serverAction = server
                }
              } label: {
                Label("Manage", systemImage: "slider.horizontal.3").dropdownLabel()
              }.accessibilityLabel("Manage " + server.name)
            }.padding(.vertical, display.density.rowPadding).groupedRow()
          }
          ForEach(items) { item in
            HStack {
              VStack(alignment: .leading, spacing: 4) {
                Text(item.asset.name).scaledFont(.headline).textSelection(.enabled)
                Text(summary(item)).scaledFont(.caption).foregroundStyle(Palette.detail)
              }
              Spacer()
              Menu {
                Button {
                  model.restoreFromTrash(item.id)
                } label: {
                  Label("Restore", systemImage: "arrow.uturn.backward")
                }
                .help("Put this skill back in your library.")
                Button(role: .destructive) {
                  deleting = item
                } label: {
                  Label("Delete permanently…", systemImage: "trash")
                }
              } label: {
                Label("Manage", systemImage: "slider.horizontal.3").dropdownLabel()
              }.accessibilityLabel("Manage " + item.asset.name)
            }.padding(.vertical, display.density.rowPadding).groupedRow()
          }
        }.listStyle(.plain).scrollContentBackground(.hidden)
      }
      .confirmationDialog(
        "Delete " + (deleting?.asset.name ?? "") + " permanently?",
        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
        presenting: deleting
      ) { item in
        Button("Delete permanently", role: .destructive) { model.deleteFromTrash(item) }
        Button("Cancel", role: .cancel) {}
      } message: { item in
        Text(
          "Deletes its \(item.asset.revisions.count) saved revision\(item.asset.revisions.count == 1 ? "" : "s") from this workspace. Installed copies stay on disk. This can't be undone."
        )
      }
      .confirmationDialog(
        restoringServer ? "Restore MCP server?" : "Remove from Trash?",
        isPresented: Binding(get: { serverAction != nil }, set: { if !$0 { serverAction = nil } }),
        presenting: serverAction
      ) { item in
        if restoringServer {
          Button("Restore") {
            model.changeLibrary(done: "Restored " + item.name + ".") {
              try $0.manageServerTrash(item, restore: true)
            }
          }
        } else {
          Button("Remove from Trash", role: .destructive) {
            model.changeLibrary(done: "Removed from Trash.") {
              try $0.manageServerTrash(item, restore: false)
            }
          }
        }
        Button("Cancel", role: .cancel) {}
      } message: { item in
        Text(
          restoringServer
            ? "Restore \(item.name) in \(item.path)? This can re-enable tools or local commands. Only restore servers you trust."
            : "Remove \(item.name) from Trash? File backups are kept separately.")
      }
      .confirmationDialog(
        "Empty Trash?", isPresented: $emptying
      ) {
        Button(
          "Empty Trash",
          role: .destructive
        ) {
          model.emptyTrash(expected: model.library?.trash?.map(\.id) ?? [], servers: servers)
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(
          "Remove \(items.count) skills and \(servers.count) MCP servers from Trash? Saved skill revisions will be deleted. Installed copies and configuration backups stay on disk. This can't be undone."
        )
      }
    }
  }
  func summary(_ item: TrashedSkill) -> String {
    var parts = [
      "Removed " + display.dateStyle.format(item.removedAt),
      "\(item.asset.revisions.count) saved revision\(item.asset.revisions.count == 1 ? "" : "s")",
    ]
    if !item.profiles.isEmpty { parts.append("Projects: " + item.profiles.joined(separator: ", ")) }
    return parts.joined(separator: " · ")
  }
}

struct ConnectionReportView: View {
  let report: MCPConnectionReport
  var body: some View {
    let (icon, color): (String, Color) =
      switch report.outcome {
      case .connected: ("checkmark.circle.fill", .green)
      case .signInRequired, .olderTransport: ("exclamationmark.triangle.fill", .orange)
      case .failed: ("xmark.octagon.fill", .red)
      }
    VStack(alignment: .leading, spacing: 4) {
      Label {
        Text(report.title).scaledFont(.body, weight: .semibold)
      } icon: {
        Image(systemName: icon).foregroundStyle(color)
      }
      ForEach(report.lines.dropFirst(), id: \.self) { line in
        Text(line).scaledFont(.callout).foregroundStyle(Palette.detail)
      }
    }.textSelection(.enabled)
  }
}
