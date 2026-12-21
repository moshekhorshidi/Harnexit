import AppKit
import HarnexitKit
import SwiftUI

// Use the property-wrapper form with Command Line Tools SDKs as well as Xcode.
typealias ViewState<Value> = State<Value>

@main struct HarnexitApp: App {
  @StateObject var model = Model()
  var body: some Scene {
    Window("Harnexit", id: "workspace") {
      // Tall enough to show all of Home without scrolling at the default text size.
      Workspace().environmentObject(model).frame(minWidth: 820, minHeight: 660)
        .displaySettings()
    }.defaultSize(width: 1120, height: 780)
      .commands {
        TextSizeCommands()
        CommandGroup(after: .appInfo) {
          Button("Check for Updates…") { model.checkForUpdates() }
        }
        CommandGroup(replacing: .help) {
          Link("Harnexit Documentation", destination: UpdateCheck.documentation)
          Link("Release Notes", destination: UpdateCheck.releasesPage)
          Link("Contribute to Harnexit", destination: UpdateCheck.contributing)
        }
      }
    Settings {
      SettingsView().displaySettings().environmentObject(model)
    }
  }
}

enum SectionID: Hashable {
  case home, harnesses, library, projects, mcp, repo, trash, team
  case context(ContextKind)
  /// Opens a web page; never selected.
  case link(AboutLink)
  static let workspace: [SectionID] = [.harnesses, .library, .projects, .mcp, .repo, .trash]
  static let about: [SectionID] = AboutLink.allCases.map(SectionID.link) + [.team]
  var title: String {
    switch self {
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
  var icon: String {
    switch self {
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
func folder(title: String) -> URL? {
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
  @AppStorage(AppInfo.automaticUpdatesKey) var automaticUpdates = true
  var body: some View {
    NavigationSplitView {
      WorkspaceSidebar(section: $section)
    } detail: {
      VStack(alignment: .leading, spacing: 0) {
        if section == .team {
          TeamView()
        } else if model.home == nil || section == nil || section == .home {
          HomeView(section: $section, open: choose)
        } else {
          Group {
            switch section ?? .home {
            case .home, .team, .link: EmptyView()
            case .harnesses: HarnessesView()
            case .library:
              LibraryView(importSkill: { section = .harnesses }, projects: { section = .projects })
            case .projects: ProjectsView { section = .harnesses }
            case .mcp: MCPView()
            case .repo: RepoView(openClone: openClone)
            case .trash: TrashView()
            case .context(let kind): ContextView(kind: kind).id(kind)
            }
          }.id(model.home)
        }
        if !model.message.isEmpty || model.busy {
          Divider()
          HStack {
            if model.busy {
              ProgressView().controlSize(.small)
              Text("Working…")
            } else {
              Text(model.message).textSelection(.enabled)
              if let item = model.undoTrash {
                Button("Undo") { model.restoreFromTrash(item) }
                Button("Show Trash") { section = .trash }
              }
            }
          }.scaledFont(.callout).padding(10)
        }
      }
      .scaledControls().workspaceSurface()
      // Any text can be selected and copied with ⌘C.
      .textSelection(.enabled)
      .navigationTitle(
        section == .team
          ? "Team Harnexit" : model.home == nil ? "Harnexit" : (section ?? .home).title
      )
      // The open folder, shown under the title on every page.
      .navigationSubtitle(
        model.home.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? ""
      )
      .toolbar {
        Menu {
          if !model.repos.isEmpty {
            Section("Team repositories") {
              ForEach(model.repos, id: \.self) { path in
                Button {
                  model.open(URL(fileURLWithPath: path))
                  section = .repo
                } label: {
                  Text((path as NSString).lastPathComponent)
                  Text((path as NSString).abbreviatingWithTildeInPath)
                }
              }
            }
          }
          Button("Open a clone…") { openClone() }
          Button("Clone from URL…") { model.cloning = true }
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
    .sheet(item: $model.review) { review in ReviewView(review: review).textSelection(.enabled) }
    .sheet(item: $model.editor) { editor in
      DocumentEditor(
        title: editor.name, subtitle: "SKILL.md",
        note: "Sync separately to update installed copies.",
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
    .task { if automaticUpdates && AppInfo.isInstalledApp { model.checkForUpdates() } }
    .alert(
      "Harnexit",
      isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
    ) {
      Button("OK") { model.error = nil }
    } message: {
      Text(model.error ?? "")
    }
  }
  func choose() { if let url = folder(title: "Open workspace") { model.open(url) } }
  func openClone() {
    guard let url = folder(title: "Open clone") else { return }
    model.openClone(url)
    section = .repo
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
  var body: some View {
    let items = (model.library?.trash ?? []).sorted { $0.removedAt > $1.removedAt }
    if items.isEmpty {
      ContentUnavailableView(
        "Trash is empty", systemImage: "trash",
        description: Text(
          "Skills you move to Trash from the library appear here. Restore one to get back its history, projects and installation records."
        )
      )
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top) {
          Text(
            "Restore puts a skill back in your library with its history and projects. Installed files were never touched. Delete permanently frees the space its revisions use."
          ).scaledFont(.callout).foregroundStyle(Palette.detail)
          Spacer()
          Button("Empty Trash…", role: .destructive) { emptying = true }
        }.padding()
        List(items) { item in
          HStack {
            VStack(alignment: .leading, spacing: 4) {
              Text(item.asset.name).scaledFont(.headline).textSelection(.enabled)
              Text(summary(item)).scaledFont(.caption).foregroundStyle(Palette.detail)
            }
            Spacer()
            ActionRow {
              Button("Restore") { model.restoreFromTrash(item.id) }
                .help("Put this skill back in your library.")
              Button("Delete permanently…") { deleting = item }
            }
          }.padding(.vertical, display.density.rowPadding).groupedRow()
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
        "Empty Trash?", isPresented: $emptying
      ) {
        Button(
          "Delete \(items.count) skill\(items.count == 1 ? "" : "s") permanently",
          role: .destructive
        ) {
          model.emptyTrash(expected: model.library?.trash?.map(\.id) ?? [])
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(
          "Permanently deletes " + items.map(\.asset.name).joined(separator: ", ")
            + " and their saved revisions. Installed copies stay on disk. This can't be undone.")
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
