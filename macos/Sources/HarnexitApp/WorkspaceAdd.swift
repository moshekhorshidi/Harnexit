import AppKit
import HarnexitKit
import SwiftUI

enum AddRoute: Identifiable {
  case sources(Harness?)
  case folder(URL)
  case github, create
  case template(ContextKind)
  var id: String { String(describing: self) }
}

struct AddMenu: View {
  @EnvironmentObject var model: Model
  let navigate: (SectionID) -> Void
  var body: some View {
    Menu {
      Button {
        model.adding = .sources(nil)
      } label: {
        Label("Install skill…", systemImage: "square.and.arrow.down")
      }
      Button {
        model.adding = .create
      } label: {
        Label("New skill…", systemImage: "doc.badge.plus")
      }
      Button {
        guard model.allowDiscard() else { return }
        model.startAddingServer = true
        model.newServerRequest += 1
        navigate(.mcp)
      } label: {
        Label("MCP server…", systemImage: SectionID.mcp.icon)
      }
      Divider()
      ForEach([ContextKind.instructions, .subagents, .rules, .commands], id: \.self) { kind in
        Button {
          model.adding = .template(kind)
        } label: {
          Label(kind.title + "…", systemImage: kind.icon)
        }
      }
      Divider()
      Button("Import from folder…") {
        if let url = folder(title: "Review contents") { model.adding = .folder(url) }
      }
      Button("Import from GitHub…") { model.adding = .github }
      Button("Import from harness…") { if model.allowDiscard() { navigate(.harnesses) } }
    } label: {
      HStack(spacing: 5) {
        Text("Add").font(.body.weight(.semibold))
        Image(systemName: "chevron.down").font(.caption2.bold())
      }
      .foregroundStyle(Palette.accent)
      .padding(.horizontal, 11).padding(.vertical, 5)
      .background(Palette.change, in: Capsule())
      .overlay(Capsule().strokeBorder(Palette.accent.opacity(0.25)))
      .contentShape(Capsule())
      .padding(.horizontal, 4)
    }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("Add to workspace")
    .accessibilityLabel("Add to workspace")
    .disabled(model.busy)
  }
}

struct ImportSheet: View {
  @EnvironmentObject var model: Model
  @Environment(\.dismiss) private var dismiss
  let home: URL
  let route: AddRoute
  let navigate: (SectionID) -> Void
  @ViewState private var page: AddRoute = .sources(nil)
  @ViewState private var url = ""
  @ViewState private var name = ""
  @ViewState private var summary = ""
  @ViewState private var instructions = ""
  @ViewState private var plan: WorkspaceImport?
  @ViewState private var focus: String?
  @ViewState private var selected = Set<String>()
  @ViewState private var file = ""
  @ViewState private var result: WorkspaceImport.Result?
  @ViewState private var problem = ""
  @ViewState private var scanning = false
  @ViewState private var cancellation = GitCancellation()
  @ViewState private var harness: Harness?
  @ViewState private var installing = false
  @ViewState private var preview = ""
  @ViewState private var confirm = false
  @ViewState private var query = ""
  @ViewState private var showSkipped = false
  @ViewState private var discard = false
  var draft: Bool { result == nil && (!name.isEmpty || !summary.isEmpty || !instructions.isEmpty) }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Label(
          result != nil ? "Import summary" : plan != nil ? "Review import" : "Add to workspace",
          systemImage: result != nil ? "checklist" : "square.and.arrow.down"
        )
        .scaledFont(.title2, weight: .bold)
        Spacer()
        Button(result == nil ? "Cancel" : "Done") {
          if draft {
            discard = true
          } else {
            cancellation.cancel()
            dismiss()
          }
        }
        .keyboardShortcut(.cancelAction).disabled(installing)
      }
      Text("Workspace · " + (home.path as NSString).abbreviatingWithTildeInPath).foregroundStyle(
        Palette.detail
      ).lineLimit(1).truncationMode(.middle)
      Divider()
      if !problem.isEmpty {
        Text(problem).foregroundStyle(Palette.warningInk).textSelection(.enabled)
      }
      if let result {
        completion(result)
      } else if scanning {
        Spacer()
        ProgressView("Checking files and destinations…").frame(maxWidth: .infinity)
        Spacer()
      } else if let plan {
        review(plan)
      } else {
        source
      }
    }
    .padding(22).frame(width: 740, height: 555).workspaceSurface()
    .interactiveDismissDisabled(installing || draft)
    .confirmationDialog("Discard this new skill?", isPresented: $discard) {
      Button("Discard skill", role: .destructive) {
        cancellation.cancel()
        dismiss()
      }
      Button("Keep editing", role: .cancel) {}
    }
    .onAppear {
      page = route
      if case .sources(let target) = route { harness = target }
      if case .folder(let folder) = route { scan(.folder(folder)) }
    }
    .onDisappear { cancellation.cancel() }
    .onChange(of: model.home) { _, current in if current != home { dismiss() } }
  }

  @ViewBuilder var source: some View {
    switch page {
    case .create:
      Text("Create a skill").scaledFont(.headline)
      TextField("Skill name, such as review-changes", text: $name).workspaceField()
      TextField("When should an agent use this skill?", text: $summary).workspaceField()
      Text("Instructions").bold()
      TextEditor(text: $instructions).font(.body.monospaced()).padding(6)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.secondary.opacity(0.4)))
      HStack {
        back
        Spacer()
        Button("Review skill") { scan(.create) }.buttonStyle(HarnexitButtonStyle(primary: true))
      }
    case .github:
      Text("Import from GitHub").scaledFont(.headline)
      Text(
        "Enter a public repository URL. Harnexit downloads its default branch to a temporary folder and removes the checkout after inspection."
      )
      TextField("https://github.com/owner/repository", text: $url).workspaceField().onSubmit {
        scan(.github)
      }
      Text("For private repositories, use a local checkout. Never paste credentials.")
        .foregroundStyle(Palette.detail)
      Spacer()
      HStack {
        back
        Spacer()
        Button("Find items") { scan(.github) }.buttonStyle(HarnexitButtonStyle(primary: true))
          .disabled(url.isEmpty)
      }
    default:
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          Text("Install a new skill").scaledFont(.headline)
          Text(
            "Choose a source, review its files, then choose where to install."
          ).foregroundStyle(Palette.detail)
          VStack(spacing: 0) {
            option("folder", "Local folder", "Choose a skill, collection or project.") {
              if let picked = folder(title: "Review contents") { scan(.folder(picked)) }
            }
            Divider()
            option(
              "arrow.down.circle", "GitHub repository",
              "Inspect the latest version of a public repository."
            ) { page = .github }
            Divider()
            option(
              "doc.badge.plus", "Create a skill", "Write a name, description and instructions."
            ) { page = .create }
          }.flowPanel()
          Text(
            "Already using this skill in another harness? Choose Import skill in the Skill library."
          ).foregroundStyle(
            Palette.detail)
        }.frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  func option(_ icon: String, _ title: String, _ detail: String, _ action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      HStack(spacing: 14) {
        Image(systemName: icon).font(.title2).frame(width: 32)
        VStack(alignment: .leading, spacing: 4) {
          Text(title).bold()
          Text(detail).foregroundStyle(Palette.detail)
        }
        Spacer()
        Image(systemName: "chevron.right").foregroundStyle(Palette.detail)
      }.padding(10).contentShape(Rectangle())
    }.buttonStyle(.plain)
  }

  var back: some View {
    Button("Back") {
      problem = ""
      if plan != nil {
        plan = nil
        selected.removeAll()
        focus = nil
      } else {
        page = .sources(harness)
      }
    }.disabled(installing)
  }

  func scan(_ input: AddRoute) {
    guard !scanning else { return }
    problem = ""
    scanning = true
    let address = url
    let root = home
    let token = cancellation
    let title = name
    let detail = summary
    let body = instructions
    Task {
      do {
        let value = try await Task.detached(priority: .userInitiated) {
          switch input {
          case .folder(let url):
            return try WorkspaceImport.scan(url, home: root, cancellation: token)
          case .github: return try WorkspaceImport.github(address, home: root, cancellation: token)
          default:
            return try WorkspaceImport.createSkill(
              name: title, summary: detail, body: body, home: root)
          }
        }.value
        guard !token.isCancelled else { return }
        query = ""
        showSkipped = value.items.isEmpty
        plan = value
        if let first = value.items.first {
          show(first)
          if value.items.count == 1 { selected = [first.id] }
        }
      } catch { problem = error.localizedDescription }
      scanning = false
    }
  }

  func show(_ item: WorkspaceImport.Item) {
    focus = item.id
    file = item.files.first ?? ""
  }

  func review(_ plan: WorkspaceImport) -> some View {
    let matches = plan.items.filter {
      query.isEmpty || $0.title.matchesSearch(query) || $0.id.matchesSearch(query)
    }
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(verbatim: "Source · " + revealingHidden(plan.source)).lineLimit(1).truncationMode(
          .middle
        ).help(plan.source)
        Spacer()
        if !plan.issues.isEmpty {
          Button(showSkipped ? "Show items" : "Skipped (\(plan.issues.count))") {
            showSkipped.toggle()
          }
        }
      }
      if showSkipped {
        ScrollView {
          VStack(alignment: .leading, spacing: 10) {
            ForEach(plan.issues.indices, id: \.self) { i in
              Label(revealingHidden(plan.issues[i]), systemImage: "exclamationmark.triangle")
                .foregroundStyle(Palette.warningInk).textSelection(.enabled)
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxHeight: .infinity)
      } else {
        HStack(alignment: .top, spacing: 14) {
          VStack {
            if plan.items.count > 5 {
              TextField("Find an item", text: $query).workspaceField()
                .onChange(of: query) { _, text in
                  if let match = plan.items.first(where: {
                    text.isEmpty || $0.title.matchesSearch(text) || $0.id.matchesSearch(text)
                  }) {
                    show(match)
                  }
                }
            }
            ScrollView {
              LazyVStack(alignment: .leading, spacing: 5) {
                if plan.items.isEmpty { Text("No supported new items found.").bold() }
                if !plan.items.isEmpty && matches.isEmpty { Text("No matching items") }
                ForEach(matches) { item in
                  HStack {
                    Toggle(
                      "Include " + item.title,
                      isOn: Binding(
                        get: { selected.contains(item.id) },
                        set: { on in
                          if on {
                            selected.insert(item.id)
                            show(item)
                          } else {
                            selected.remove(item.id)
                          }
                        })
                    ).labelsHidden()
                    Button {
                      show(item)
                    } label: {
                      VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: revealingHidden(item.title)).bold().lineLimit(1)
                        Text(item.kind?.title ?? "Skill").foregroundStyle(Palette.detail)
                      }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if !item.warnings.isEmpty {
                      Image(systemName: "exclamationmark.triangle").foregroundStyle(
                        Palette.warningInk)
                    }
                  }.padding(8).background(
                    focus == item.id ? Palette.change : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8))
                }
              }
            }
          }.frame(width: 244)
          Divider()
          if let item = matches.first(where: { $0.id == focus }) {
            VStack(alignment: .leading, spacing: 8) {
              Text(verbatim: "To " + revealingHidden(item.destination)).bold().lineLimit(2)
              Text(verbatim: revealingHidden(item.id)).foregroundStyle(Palette.detail).lineLimit(1)
                .truncationMode(.middle)
              if !item.warnings.isEmpty {
                Text(
                  "Includes \(item.warnings.count) script or executable files. Review before use."
                ).foregroundStyle(Palette.warningInk)
              }
              if item.files.count > 1 {
                Picker("File", selection: $file) {
                  ForEach(item.files, id: \.self) { path in
                    Text(
                      verbatim: (item.warnings.contains("Review script: " + revealingHidden(path))
                        ? "⚠ " : "") + revealingHidden(path)
                    ).tag(path)
                  }
                }.workspacePicker()
              }
              ScrollView {
                Text(verbatim: preview).font(.body.monospaced()).textSelection(.enabled).frame(
                  maxWidth: .infinity, alignment: .leading)
              }.id(file).task(id: item.id + "\u{0}" + file) {
                let key = file
                preview = ""
                let text = await Task.detached { item.preview(key) }.value
                if !Task.isCancelled { preview = text }
              }
            }.frame(maxWidth: .infinity, alignment: .leading)
          } else {
            Spacer()
          }
        }.frame(maxHeight: .infinity)
      }
      Divider()
      Text("Only add trusted content. Agents may follow instructions or run bundled scripts.")
        .foregroundStyle(Palette.detail)
      HStack {
        back
        Text("\(selected.count) selected")
        Spacer()
        Button("Add selected…") { confirm = true }.buttonStyle(HarnexitButtonStyle(primary: true))
          .disabled(showSkipped || selected.isEmpty || model.busy || installing)
      }
    }.disabled(installing)
      .confirmationDialog("Add \(selected.count) items to this workspace?", isPresented: $confirm) {
        Button("Add to workspace") { apply(plan) }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(
          "Context files are created in the paths shown. Skills go to the library first. Review installation separately."
        )
      }
  }

  func apply(_ plan: WorkspaceImport) {
    guard home == model.home, !model.busy else { return }
    installing = true
    let ids = selected
    model.run(
      { plan.apply(ids) }, label: "Import workspace items",
      failed: { message in
        installing = false
        problem = message
      },
      done: { outcome in
        installing = false
        result = outcome
        model.refresh(localOnly: true)
      })
  }

  func completion(_ result: WorkspaceImport.Result) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(
        "\(result.skills.count) skills added to the library · \(result.paths.count) context files created"
      ).scaledFont(.headline)
      ScrollView {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(result.skills + result.paths, id: \.self) { path in
            Label(revealingHidden(path), systemImage: "checkmark.circle")
          }
          ForEach(result.failures.indices, id: \.self) { i in
            Text(verbatim: revealingHidden(result.failures[i])).foregroundStyle(Palette.warningInk)
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }
      if !result.skills.isEmpty {
        Divider()
        Text("Install the new skills in a harness").bold()
        Text(
          "Review shared folders before installing. Missing harness folders will be created. You can also sync later from Skill library."
        ).foregroundStyle(Palette.detail)
        HStack {
          Picker("Harness", selection: $harness) {
            Text("Choose a harness").tag(Harness?.none)
            ForEach(Harness.allCases) { Text($0.rawValue).tag(Optional($0)) }
          }.workspacePicker()
          Button("Review installation…") {
            guard let harness, model.allowDiscard() else { return }
            dismiss()
            navigate(.library)
            model.plan(result.skills, harness, true, allowNewRoot: true)
          }.buttonStyle(HarnexitButtonStyle(primary: true)).disabled(harness == nil || model.busy)
        }
      }
    }
  }

}
