import AppKit
import HubKit
import SwiftUI

// Use the property-wrapper form with Command Line Tools SDKs as well as Xcode.
typealias ViewState<Value> = State<Value>

@main struct HubApp: App {
  @StateObject var model = Model()
  var body: some Scene {
    Window("MK Skill Ledger", id: "workspace") {
      Workspace().environmentObject(model).frame(minWidth: 780, minHeight: 510)
    }.defaultSize(width: 1060, height: 700)
  }
}

enum SectionID: String, CaseIterable, Identifiable {
  case harnesses = "Harnesses"
  case library = "Skill library"
  case profiles = "Profiles"
  case mcp = "MCP configuration"
  var id: Self { self }
  var icon: String {
    switch self {
    case .harnesses: return "square.stack.3d.up"
    case .library: return "books.vertical"
    case .profiles: return "rectangle.3.group"
    case .mcp: return "point.3.connected.trianglepath.dotted"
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
  @ViewState var section: SectionID? = .harnesses
  @ViewState var search = ""
  var body: some View {
    NavigationSplitView {
      List(SectionID.allCases, selection: $section) { item in
        Label(item.rawValue, systemImage: item.icon).tag(item)
      }
      .navigationSplitViewColumnWidth(min: 160, ideal: 198)
      .safeAreaInset(edge: .bottom) {
        if let home = model.home {
          VStack(alignment: .leading, spacing: 5) {
            Label("Workspace", systemImage: "folder").font(.caption.bold())
            Text(home.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
          }.frame(maxWidth: .infinity, alignment: .leading).padding()
        }
      }
    } detail: {
      VStack(alignment: .leading, spacing: 0) {
        if model.home == nil {
          VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "square.stack.3d.up.fill").font(.system(size: 50)).foregroundStyle(
              .teal)
            Text("Open your agent workspace").font(.largeTitle.bold())
            Text(
              "Find skills for Claude Code, Cursor, and Codex. MK Skill Ledger keeps reviewed copies and revision history in .harness-hub inside the folder you open."
            )
            .foregroundStyle(.secondary).textSelection(.enabled)
            HStack {
              Button("Use my home folder") {
                model.open(FileManager.default.homeDirectoryForCurrentUser)
              }.buttonStyle(.borderedProminent)
              Button("Choose folder…") { choose() }
            }
          }.padding(40).frame(maxWidth: 620, maxHeight: .infinity, alignment: .leading)
        } else {
          switch section ?? .harnesses {
          case .harnesses: inventory
          case .library: LibraryView()
          case .profiles: ProfileView()
          case .mcp: MCPView()
          }
        }
        if !model.message.isEmpty || model.busy {
          Divider()
          HStack {
            if model.busy {
              ProgressView().controlSize(.small)
              Text("Working…")
            } else {
              Text(model.message).textSelection(.enabled)
            }
          }.font(.callout).padding(10)
        }
      }
      .navigationTitle(model.home == nil ? "MK Skill Ledger" : (section ?? .harnesses).rawValue)
      .toolbar {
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
                model.message = "Library and profiles restored."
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
    .sheet(item: $model.review) { review in ReviewView(review: review) }
    .sheet(item: $model.editor) { editor in EditorView(item: editor) }
    .alert(
      "MK Skill Ledger",
      isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })
    ) {
      Button("OK") { model.error = nil }
    } message: {
      Text(model.error ?? "")
    }
  }
  func choose() { if let url = folder(title: "Open workspace") { model.open(url) } }
  var inventory: some View {
    VStack(alignment: .leading, spacing: 8) {
      TextField("Find a skill", text: $search).textFieldStyle(.roundedBorder).padding([
        .horizontal, .top,
      ])
      List {
        ForEach(model.installations) { item in
          Section {
            ForEach(item.issues, id: \.self) { issue in
              Label(
                "Partial inventory at " + issue.path + ". " + issue.message,
                systemImage: "exclamationmark.triangle"
              )
              .textSelection(.enabled)
            }
            if !item.present && item.issues.isEmpty {
              Text("Skills folder absent").foregroundStyle(.secondary)
            } else if item.skills.isEmpty && item.issues.isEmpty {
              Text("No installed skills").foregroundStyle(.secondary)
            }
            ForEach(
              item.skills.filter {
                search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
              }
            ) { skill in
              HStack {
                Image(systemName: "doc.text").foregroundStyle(.secondary)
                VStack(alignment: .leading) {
                  Text(skill.name)
                  Text(skill.id).font(.caption).foregroundStyle(.secondary)
                }.textSelection(.enabled)
                Spacer()
                if skill.linked {
                  Text("Linked · unmanaged").font(.caption)
                } else if skill.path.contains("/") {
                  Text("Nested · inventory only").font(.caption)
                } else {
                  Button("Review import") {
                    model.plan([skill.name], item.harness, false, source: skill.root)
                  }
                }
              }
            }
          } header: {
            HStack {
              Text(item.harness.rawValue)
              Spacer()
              Text("Names: \(item.uniqueCount) · Entries: \(item.skills.count)")
            }
          }
        }
      }
    }
  }
}

struct ReviewView: View {
  @EnvironmentObject var model: Model
  let review: Review
  @ViewState private var confirmOverlap = false
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(review.plans.first?.deploying == true ? "Review sync" : "Review import").font(
        .title.bold())
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(review.plans, id: \.name) { plan in
            Text(plan.name).font(.headline)
            let path = [model.home?.path ?? "", plan.root.rawValue, "skills", plan.name].joined(
              separator: "/")
            if plan.deploying && plan.notice == nil {
              Text(
                "Visible to "
                  + Harness.allCases.filter { $0.readRoots.contains(plan.root) }.map(\.rawValue)
                  .joined(separator: ", ")
              ).font(.caption)
            }
            Text(plan.deploying ? "Library → \(path)" : "\(path) → Library").font(.callout)
            if let warning = plan.overlapWarning {
              Label(warning, systemImage: "exclamationmark.triangle")
            }
            if let notice = plan.notice {
              Text(notice)
            } else {
              Text(
                plan.previous == nil
                  ? "Create new copy"
                  : plan.previous == plan.digest
                    ? "Identical content" : "Replace reviewed revision \(plan.previous!.prefix(10))"
              )
            }
            Text(
              "\(plan.files.count) entries · \(ByteCountFormatter.string(fromByteCount: Int64(plan.bytes), countStyle: .file))"
            ).foregroundStyle(.secondary)
            ForEach(plan.changes, id: \.self) {
              Text($0).font(.system(.caption, design: .monospaced))
            }
            ForEach(plan.textChanges.keys.sorted(), id: \.self) { path in
              DisclosureGroup(path) {
                Text(plan.textChanges[path] ?? "").font(.system(.caption, design: .monospaced))
              }
            }
            Divider()
          }
        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
      }
      let needsConfirmation = review.plans.contains { $0.overlapWarning != nil }
      if needsConfirmation {
        Toggle("Allow the overlapping skill copies listed above", isOn: $confirmOverlap)
      }
      HStack {
        Spacer()
        Button("Cancel") { model.review = nil }.keyboardShortcut(.cancelAction)
        Button("Apply reviewed changes") {
          model.apply(review.plans, confirmOverlap: confirmOverlap)
        }.buttonStyle(
          .borderedProminent
        ).disabled(needsConfirmation && !confirmOverlap)
      }
    }.padding(24).frame(width: 600, height: 480)
  }
}

struct EditorView: View {
  @EnvironmentObject var model: Model
  @ViewState var item: Editor
  var body: some View {
    VStack(alignment: .leading) {
      Text(item.name).font(.title2.bold())
      Text("SKILL.md").font(.caption).foregroundStyle(.secondary)
      TextEditor(text: $item.text).font(.system(.body, design: .monospaced))
      HStack {
        Spacer()
        Button("Cancel") { model.editor = nil }
        Button("Save revision") { model.save(item) }.buttonStyle(.borderedProminent)
      }
    }.padding(20).frame(width: 650, height: 500).disabled(model.busy)
  }
}

struct LibraryOperation: Identifiable {
  let id = UUID()
  let title: String
  let detail: String
  let action: () -> Void
}
struct LibraryView: View {
  @EnvironmentObject var model: Model
  @ViewState var selected: Asset?
  @ViewState var revision = ""
  @ViewState var operation: LibraryOperation?
  var body: some View {
    let assets = (model.library?.assets ?? []).sorted { $0.name < $1.name }
    if assets.isEmpty {
      ContentUnavailableView(
        "Your library is empty", systemImage: "books.vertical",
        description: Text("Choose Review import next to a skill in Harnesses."))
    } else {
      List(assets) { asset in
        VStack(alignment: .leading, spacing: 9) {
          Text(asset.name).font(.headline).textSelection(.enabled)
          Text("\(asset.revisions.count) saved revisions · \(asset.current.prefix(10))").font(
            .caption
          ).foregroundStyle(.secondary)
          HStack {
            Button("Edit SKILL.md") { model.edit(asset.name) }
            Menu("Sync to…") {
              ForEach(Harness.allCases) { h in
                Button(h.rawValue) { model.plan([asset.name], h, true) }
              }
            }
            Menu("History") {
              ForEach(asset.revisions.reversed(), id: \.self) { digest in
                Button(
                  (asset.savedAt?[digest]?.formatted() ?? "Earlier revision") + " · "
                    + String(digest.prefix(10)) + (digest == asset.current ? " (current)" : "")
                ) {
                  selected = asset
                  revision = digest
                }.disabled(digest == asset.current)
              }
            }
            Menu("Manage") {
              ForEach(SkillRoot.allCases, id: \.self) { root in
                let key = root.rawValue + "/" + asset.name
                if model.library?.ownedCopies?.contains(key) == true,
                  let digest = model.library?.deployments[key]
                {
                  Button("Uninstall from " + root.rawValue) {
                    operation = LibraryOperation(
                      title: "Remove installed copy?",
                      detail: root.rawValue + "/skills/" + asset.name
                    ) {
                      model.changeLibrary {
                        try $0.removeCopy(name: asset.name, root: root, expected: digest)
                      }
                    }
                  }
                }
              }
              Button("Prune old revisions…") {
                operation = LibraryOperation(
                  title: "Prune old revisions?",
                  detail:
                    "Export a backup to keep the complete history. The current revision and deployment baselines are retained."
                ) {
                  model.changeLibrary { try $0.prune(asset) }
                }
              }
              Button("Remove from library…") {
                operation = LibraryOperation(
                  title: "Remove " + asset.name + " from library?",
                  detail:
                    "This discards unreferenced history and profile memberships. Installed files stay on disk. Export a backup to preserve history."
                ) {
                  model.changeLibrary { try $0.forget(asset) }
                }
              }
            }
          }.fixedSize()
        }.padding(.vertical, 6)
      }.alert(item: $operation) { op in
        Alert(
          title: Text(op.title), message: Text(op.detail),
          primaryButton: .destructive(Text("Confirm"), action: op.action),
          secondaryButton: .cancel())
      }.confirmationDialog(
        "Restore this library revision?",
        isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
        presenting: selected
      ) { asset in
        Button("Restore revision") { model.restore(asset, revision) }
      } message: { _ in
        Text("Installed copies can be updated afterwards with Sync to.")
      }
    }
  }
}

struct ProfileView: View {
  @EnvironmentObject var model: Model
  @ViewState var name = ""
  @ViewState var selected = Set<UUID>()
  @ViewState var target = Harness.cursor
  @ViewState var editing: [UUID]?
  @ViewState var deleting: String?
  var body: some View {
    let assets = model.library?.assets ?? []
    let profiles = model.library?.profiles ?? [:]
    Form {
      Section(editing == nil ? "Create a skill profile" : "Edit profile") {
        TextField("Profile name", text: $name).disabled(editing != nil)
        ForEach(assets) { asset in
          Toggle(
            asset.name,
            isOn: Binding(
              get: { selected.contains(asset.id) },
              set: { on in
                if on { selected.insert(asset.id) } else { selected.remove(asset.id) }
              }))
        }
        Button("Save profile") {
          model.profile(name, selected, expected: editing)
          editing = nil
          name = ""
          selected = []
        }.disabled(selected.isEmpty || name.isEmpty || (editing == nil && profiles[name] != nil))
      }
      Section("Saved profiles") {
        Picker("Sync destination", selection: $target) {
          ForEach(Harness.allCases) { Text($0.rawValue).tag($0) }
        }
        ForEach(profiles.keys.sorted(), id: \.self) { key in
          HStack {
            Text(key)
            Spacer()
            Button("Edit") {
              name = key
              editing = profiles[key]
              selected = Set(profiles[key] ?? [])
            }
            Button("Delete…") { deleting = key }
            Button("Review sync") {
              model.plan(
                assets.filter { profiles[key]?.contains($0.id) == true }.map(\.name), target, true)
            }
          }
        }
      }
    }.formStyle(.grouped)
      .confirmationDialog(
        "Delete this profile?",
        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
        presenting: deleting
      ) { key in
        Button("Delete " + key, role: .destructive) {
          let expected = profiles[key] ?? []
          model.changeLibrary { try $0.deleteProfile(key, expected: expected) }
        }
      }
  }
}

struct MCPView: View {
  @EnvironmentObject var model: Model
  @ViewState var harness = MCPTarget.claude
  @ViewState var name = ""
  @ViewState var endpoint = ""
  var body: some View {
    let config = try? MCPConfig(target: harness, name: name, endpoint: endpoint)
    Form {
      Section("Project HTTP server") {
        Picker("Harness", selection: $harness) {
          ForEach(MCPTarget.allCases) { Text($0.rawValue).tag($0) }
        }
        TextField("Server name", text: $name)
        TextField("HTTPS endpoint", text: $endpoint)
      }
      if let config {
        Section(config.relativePath) {
          Text(config.text).font(.system(.body, design: .monospaced)).textSelection(.enabled)
          HStack {
            Button("Copy configuration") {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(config.text, forType: .string)
              model.message = "Configuration copied."
            }
            Button("Create in project…") {
              guard let project = folder(title: "Create configuration") else { return }
              model.run({ try config.create(in: project) }) {
                model.message = "Created \(config.relativePath) in \(project.lastPathComponent)."
              }
            }
          }
        }
      } else {
        Text("Enter a server name and HTTPS endpoint to preview the configuration.")
          .foregroundStyle(.secondary)
      }
    }.formStyle(.grouped)
  }
}
