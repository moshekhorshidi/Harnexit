import AppKit
import HarnexitKit
import SwiftUI

extension View {
  func flowPanel() -> some View {
    padding(18).frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.panel, in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.border))
  }
}

struct FirstSteps<Actions: View>: View {
  let icon: String
  let title: String
  let detail: String
  let steps: [(String, String, String)]
  @ViewBuilder var actions: Actions
  var body: some View {
    GeometryReader { geometry in
      ScrollView {
        VStack(spacing: 20) {
          Image(systemName: icon).font(.system(size: 34, weight: .medium)).foregroundStyle(
            Palette.accent
          )
          .frame(width: 76, height: 76).background(
            Palette.change, in: RoundedRectangle(cornerRadius: 21))
          VStack(spacing: 8) {
            Text(title).scaledFont(.largeTitle, weight: .bold)
            Text(detail).scaledFont(.body).foregroundStyle(Palette.detail).frame(maxWidth: 465)
          }.multilineTextAlignment(.center)
          VStack(alignment: .leading, spacing: 14) {
            ForEach(steps.indices, id: \.self) { i in
              let step = steps[i]
              if i > 0 { Divider() }
              HStack(spacing: 14) {
                Image(systemName: step.0).scaledFont(.title2).frame(width: 38, height: 38)
                  .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                  Text(step.1).scaledFont(.headline)
                  Text(step.2).scaledFont(.callout).foregroundStyle(Palette.detail).fixedSize(
                    horizontal: false, vertical: true)
                }
              }
            }
          }.flowPanel()
          ActionRow { actions }
        }.frame(maxWidth: 540).padding(28).frame(
          maxWidth: .infinity, minHeight: geometry.size.height)
      }
    }
  }
}

struct ProjectsView: View {
  @EnvironmentObject var model: Model
  var importSkill: () -> Void
  @ViewState var draft: ProjectDraft?
  @ViewState var selection: String?
  @ViewState var deleting: String?
  @ViewState var search = ""
  var assets: [Asset] { model.library?.assets ?? [] }
  var profiles: [String: [UUID]] { model.library?.profiles ?? [:] }
  var keys: [String] {
    profiles.keys.filter { search.isEmpty || $0.matchesSearch(search) }.sorted()
  }
  func create() {
    model.fileProblem = nil
    draft = ProjectDraft()
  }
  var body: some View {
    Group {
      if profiles.isEmpty {
        FirstSteps(
          icon: "folder.badge.plus", title: "Create your first project",
          detail:
            "A project is a group of skills you can install together. For example, a release project could include code review and testing.",
          steps: [
            (
              "books.vertical", "Choose skills",
              assets.isEmpty
                ? "Import your first skill from Harnesses to get started."
                : "Select the skills you want from your library."
            ),
            ("folder", "Save the group", "Give it a name you’ll recognize, like Release QA."),
            (
              "arrow.triangle.2.circlepath", "Sync when you’re ready",
              "Choose a harness and review each change before installing."
            ),
          ]
        ) {
          if assets.isEmpty {
            Button("Import a skill…", action: importSkill).buttonStyle(
              HarnexitButtonStyle(primary: true))
          } else {
            Button(action: create) { Label("New project…", systemImage: "plus") }.buttonStyle(
              HarnexitButtonStyle(primary: true))
          }
        }
      } else {
        HStack(spacing: 0) {
          VStack(alignment: .leading, spacing: 14) {
            Button(action: create) {
              Label("New project…", systemImage: "plus").frame(maxWidth: .infinity)
            }.buttonStyle(HarnexitButtonStyle(primary: true))
            TextField("Find a project", text: $search).workspaceField()
            WorkspaceChoices(
              ids: keys, selection: Binding(get: { current }, set: { selection = $0 })
            ) {
              ForEach(keys, id: \.self) { key in
                WorkspaceChoice(
                  selected: current == key, icon: "folder", action: { selection = key }
                ) {
                  VStack(alignment: .leading, spacing: 4) {
                    Text(key).scaledFont(.headline)
                    Text(plural(profiles[key]?.count ?? 0, "skill")).scaledFont(.caption)
                  }
                }.id(key)
              }
            }
          }.padding(16).frame(
            minWidth: 185, idealWidth: 230, maxWidth: 265, maxHeight: .infinity, alignment: .top
          ).background(Palette.surface)
          Divider()
          if let key = current { project(key) } else { ContentUnavailableView.search(text: search) }
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .sheet(item: $draft) { item in
        ProjectEditor(
          project: item, assets: assets, names: Set(profiles.keys),
          onSaved: { key in
            search = ""
            selection = key
          }
        ) { draft = nil }
      }
      .confirmationDialog(
        "Delete this project?",
        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
        presenting: deleting
      ) { key in
        Button("Delete " + key, role: .destructive) {
          let expected = profiles[key] ?? []
          model.changeLibrary(done: "Project deleted.") {
            try $0.deleteProfile(key, expected: expected)
          }
        }
      } message: { _ in
        Text("Library skills and installed copies will stay where they are.")
      }
  }
  var current: String? { keys.first { $0 == selection } ?? keys.first }
  func project(_ key: String) -> some View {
    let members = assets.filter { profiles[key]?.contains($0.id) == true }.sorted {
      $0.name < $1.name
    }
    return ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        Text(key).scaledFont(.largeTitle, weight: .bold)
        ActionRow {
          Menu {
            Section("Choose a destination") {
              ForEach(Harness.allCases) { target in
                Button(target.rawValue) { model.plan(members.map(\.name), target, true) }
              }
            }
          } label: {
            Label("Sync skills…", systemImage: "arrow.triangle.2.circlepath").dropdownLabel()
          }.fixedSize().disabled(members.isEmpty)
          Button("Edit skills…") {
            model.fileProblem = nil
            draft = ProjectDraft(name: key, expected: profiles[key])
          }
          Button(role: .destructive) {
            deleting = key
          } label: {
            Label("Delete project…", systemImage: "trash")
          }
        }
        Text("Choose Sync skills to select a harness and review the changes before installing.")
          .scaledFont(.callout).foregroundStyle(Palette.detail)
        Divider()
        Text("Skills in this project (\(members.count))").scaledFont(.headline)
        LazyVStack(spacing: 10) {
          ForEach(members) { asset in
            HStack(alignment: .top, spacing: 12) {
              Image(systemName: "doc.text").scaledFont(.title2).foregroundStyle(Palette.accent)
              VStack(alignment: .leading, spacing: 5) {
                Text(asset.name + (asset.archived == true ? " (archived)" : "")).scaledFont(
                  .headline)
                if let description = asset.summary {
                  Text(description).scaledFont(.callout).foregroundStyle(Palette.detail)
                }
              }
            }.flowPanel()
          }
        }
      }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

struct MCPView: View {
  @EnvironmentObject var model: Model
  @ViewState var harness = MCPTarget.claude
  @ViewState var name = ""
  @ViewState var endpoint = ""
  @ViewState var testing = false
  @ViewState var report: (endpoint: String, result: MCPConnectionReport)?
  @ViewState var files: [ServerFile] = []
  @ViewState var filter: MCPTarget?
  @ViewState var selectedPath: String?
  @ViewState var selectedName: String?
  @ViewState var removing = false
  var file: ServerFile? {
    if harness == .opencode && selectedPath == nil
      && !files.contains(where: { $0.id == harness.configurationPath })
    {
      return files.first { $0.id == "opencode.jsonc" }
    }
    return files.first { $0.id == (selectedPath ?? harness.configurationPath) }
  }
  @ViewState var editing = false
  @ViewState var loaded = false
  @ViewState var initialServer: (path: String, name: String?)?
  @ViewState var savedServer: (path: String, name: String)?
  @ViewState var serverQuery = ""
  func matchingKeys(_ item: ServerFile) -> [String] {
    item.entries.keys.filter { $0.matchesSearch(serverQuery) }.sorted()
  }
  var configured: [ServerFile] { files.filter { !$0.entries.isEmpty || $0.manual } }
  var visible: [ServerFile] {
    configured.filter { item in
      guard
        item.entries.isEmpty
          ? item.id.matchesSearch(serverQuery)
          : item.entries.keys.contains(where: { $0.matchesSearch(serverQuery) })
      else { return false }
      return filter.map { item.readers.components(separatedBy: ", ").contains($0.rawValue) } ?? true
    }
  }
  var body: some View {
    Group {
      if editing {
        editor
      } else if !loaded && files.isEmpty {
        ProgressView("Finding servers…")
      } else if configured.isEmpty {
        FirstSteps(
          icon: "point.3.connected.trianglepath.dotted", title: "Connect your first MCP server",
          detail:
            "MCP lets a harness use tools from another service, such as a documentation search.",
          steps: [
            (
              "desktopcomputer", "Choose a harness",
              "Pick the app that should have access to the tools."
            ),
            (
              "link", "Enter a server address",
              "Use an HTTPS address from your provider or try Microsoft Learn."
            ),
            (
              "checkmark.shield", "Test and review",
              "See the available tools before saving to this workspace."
            ),
          ]
        ) {
          Button("Add server…") { begin() }.buttonStyle(HarnexitButtonStyle(primary: true))
          Button("Try example") { begin(example: true) }
        }
      } else {
        browser
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .task(id: model.contextVersion) {
        guard let home = model.home else {
          loaded = true
          return
        }
        let list = await Task.detached { ServerFile.discover(home) }.value
        if !Task.isCancelled {
          files = list
          loaded = true
          if !editing {
            if let initialServer,
              let item = configured.first(where: { $0.id == initialServer.path })
            {
              choose(item, initialServer.name)
            } else if let savedServer, let item = list.first(where: { $0.id == savedServer.path }),
              item.entries[savedServer.name] != nil
            {
              choose(item, savedServer.name)
            } else {
              chooseFirst()
            }
            initialServer = nil
            savedServer = nil
          }
        }
      }
      .confirmationDialog("Remove this server?", isPresented: $removing) {
        Button("Remove " + name, role: .destructive) { save(nil) }
      } message: {
        Text(
          "Remove " + name + " from " + (file?.id ?? "") + " for " + (file?.readers ?? "")
            + "? Other servers stay in place.")
      }
  }
  func chooseFirst() {
    let first = visible.first { !$0.entries.isEmpty } ?? visible.first
    if let first { choose(first, matchingKeys(first).first) } else { reset() }
  }
  func choose(_ item: ServerFile, _ key: String?) {
    selectedPath = item.id
    selectedName = key
    name = key ?? ""
    harness = filter ?? item.target
    endpoint = item.entries[name] ?? ""
    report = nil
  }
  func begin(example: Bool = false) {
    reset()
    harness = example ? .claude : filter ?? .claude
    if example {
      name = "microsoft-learn"
      endpoint = "https://learn.microsoft.com/api/mcp"
    }
    editing = true
  }
  var browser: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 12) {
        Button {
          begin()
        } label: {
          Label("Add server…", systemImage: "plus").frame(maxWidth: .infinity)
        }.buttonStyle(HarnexitButtonStyle(primary: true))
        TextField("Find a server", text: $serverQuery).workspaceField()
          .onChange(of: serverQuery) { _, _ in chooseFirst() }
        Picker("Filter by harness", selection: $filter) {
          Text("All harnesses").tag(MCPTarget?.none)
          ForEach(MCPTarget.allCases) { Text($0.rawValue).tag(Optional($0)) }
        }.workspacePicker().labelsHidden().onChange(of: filter) { _, _ in chooseFirst() }
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 6) {
            if visible.isEmpty { Text("No matching servers").foregroundStyle(Palette.detail) }
            ForEach(visible) { item in
              if item.entries.isEmpty { entry(item, nil) }
              ForEach(matchingKeys(item), id: \.self) { key in entry(item, key) }
            }
          }
        }
      }.padding(16).frame(
        minWidth: 190, idealWidth: 245, maxWidth: 285, maxHeight: .infinity, alignment: .top
      ).background(Palette.surface)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          if let item = file, selectedPath != nil {
            Label(selectedName ?? item.target.rawValue, systemImage: "server.rack").scaledFont(
              .title, weight: .bold)
            Text("Used by " + item.readers).scaledFont(.body).foregroundStyle(Palette.detail)
            if selectedName != nil {
              if !endpoint.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                  Text("Server address").scaledFont(.headline)
                  Text(endpoint).textSelection(.enabled).foregroundStyle(Palette.detail)
                  Divider()
                  connection
                }.flowPanel()
                if !item.manual { Button("Edit address…") { editing = true } }
              } else {
                Label("Local or custom server", systemImage: "terminal").scaledFont(.headline)
                Text(
                  "Harnexit only tests HTTPS addresses. It won’t run a local command. Open the configuration to manage this server."
                )
              }
            } else {
              Text(
                item.manual
                  ? "Harnexit couldn’t read this configuration safely. Open the file to review it."
                  : "No servers are configured in this file. Add a server to give your harness access to external tools."
              ).fixedSize(horizontal: false, vertical: true)
            }
            advanced(item)
          } else {
            Text(visible.isEmpty ? "No servers for this harness" : "Choose a server").scaledFont(
              .title2, weight: .bold)
            Text(
              "An MCP server gives a harness access to extra tools. Select one to check its connection or add a new one."
            )
          }
          Divider()
          Label("New to MCP?", systemImage: "lightbulb").scaledFont(.headline)
          Text(
            "Try Microsoft Learn to see how a harness can search documentation. The example only fills in the form."
          ).foregroundStyle(Palette.detail)
          Button("Try example") { begin(example: true) }
        }.frame(maxWidth: 760, alignment: .leading).padding(24).frame(
          maxWidth: .infinity, alignment: .leading)
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
  func entry(_ item: ServerFile, _ key: String?) -> some View {
    let active = selectedPath == item.id && selectedName == key
    return WorkspaceChoice(
      selected: active, icon: key == nil ? "doc.text" : "server.rack",
      action: { choose(item, key) },
      content: {
        VStack(alignment: .leading, spacing: 4) {
          Text(key ?? item.target.rawValue).scaledFont(.headline).lineLimit(2)
          Text(key == nil ? (item.manual ? "Review file" : "No servers") : item.readers).scaledFont(
            .caption)
        }
      })
  }
  func advanced(_ item: ServerFile) -> some View {
    DisclosureGroup("Advanced settings") {
      VStack(alignment: .leading, spacing: 12) {
        Text(item.id).textSelection(.enabled)
        ActionRow {
          Button("Edit configuration…") { model.editFile(item.id) }
          Button("Show in Finder") {
            if let home = model.home {
              NSWorkspace.shared.activateFileViewerSelecting([home.appendingPathComponent(item.id)])
            }
          }
        }
        if selectedName != nil && !item.manual {
          Button(role: .destructive) {
            removing = true
          } label: {
            Label("Remove server…", systemImage: "minus.circle")
          }
        }
      }.padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
    }
  }
  var address: String { endpoint.trimmingCharacters(in: .whitespacesAndNewlines) }
  var connection: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let report, report.endpoint == address {
        ConnectionReportView(report: report.result)
      } else {
        Label("Connection not tested", systemImage: "circle.dashed").foregroundStyle(Palette.detail)
      }
      Button(testing ? "Testing…" : "Test connection") { test() }.buttonStyle(
        HarnexitButtonStyle(primary: !editing)
      ).disabled(testing || MCPConfig.endpointComponents(address) == nil)
      Text("Checks the address and lists available tools without sending credentials.").scaledFont(
        .caption
      ).foregroundStyle(Palette.detail)
    }
  }
  var editor: some View {
    let adding = selectedName == nil
    let key = adding ? name.identifierWithHyphens : name
    let duplicate =
      adding
      && file?.entries.keys.contains { $0.caseInsensitiveCompare(key) == .orderedSame } == true
    let config = try? MCPConfig(target: harness, name: key, endpoint: address)
    return ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        ActionRow {
          Text(adding ? "Add an MCP server" : "Edit server address").scaledFont(
            .title, weight: .bold)
          if adding { Button("Try example") { begin(example: true) } }
        }
        Text(
          adding
            ? "Connect a harness to an external service that provides tools like search."
            : "Change where this server connects. Other settings will stay the same."
        )
        .foregroundStyle(Palette.detail)
        VStack(alignment: .leading, spacing: 12) {
          Text("1. Choose where to connect").scaledFont(.headline)
          Picker("Harness", selection: $harness) {
            ForEach(MCPTarget.allCases) { Text($0.rawValue).tag($0) }
          }.workspacePicker().disabled(!adding)
          Text("Available to " + (file?.readers ?? harness.readers) + " in this workspace.")
            .foregroundStyle(
              Palette.detail)
        }.flowPanel()
        VStack(alignment: .leading, spacing: 10) {
          Text("2. Enter server details").scaledFont(.headline)
          Text("Server name")
          TextField("For example, microsoft-learn", text: $name).workspaceField().disabled(!adding)
          if adding {
            Text(
              key != name && !key.isEmpty
                ? "Will save as " + key
                : "Use up to 64 letters, digits, hyphens or underscores. Spaces become hyphens."
            ).scaledFont(.caption)
              .foregroundStyle(Palette.detail)
          }
          Text("HTTPS address")
          TextField("https://example.org/mcp", text: $endpoint).workspaceField()
          if !endpoint.isEmpty && MCPConfig.endpointComponents(address) == nil {
            Text("Use HTTPS without credentials, a query or a fragment.").foregroundStyle(
              Palette.warningInk)
          }
          if name == "microsoft-learn" && endpoint == "https://learn.microsoft.com/api/mcp" {
            Text(
              "Microsoft Learn provides documentation search and code examples. Nothing has been saved."
            ).foregroundStyle(Palette.detail)
          }
          Divider()
          connection
        }.flowPanel()
        VStack(alignment: .leading, spacing: 12) {
          Text("3. Review and save").scaledFont(.headline)
          if let config {
            Text(
              (adding ? "Add " : "Update ") + key + " in " + (file?.id ?? config.relativePath)
                + ".")
            Text(address).foregroundStyle(Palette.detail)
            if duplicate {
              Text(
                "A server with this name already exists. Choose another name or edit the existing server."
              ).foregroundStyle(Palette.warningInk)
            }
            if file?.manual == true {
              Text("Use the file editor to preserve comments or review invalid settings.")
                .foregroundStyle(Palette.warningInk)
            }
            if let file, file.manual { Button("Open file editor…") { model.editFile(file.id) } }
            DisclosureGroup("Configuration template") {
              Text(config.text).codePreview()
              Button("Copy template") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(config.text, forType: .string)
              }
            }
          } else {
            Text(
              key.isEmpty
                ? "Enter a server name."
                : MCPConfig.endpointComponents(address) == nil
                  ? "Enter a valid HTTPS address."
                  : "Use 1 to 64 English letters, digits, hyphens or underscores for the server name."
            ).foregroundStyle(
              Palette.detail)
          }
        }.flowPanel()
      }.padding(24).frame(maxWidth: 720, alignment: .leading).frame(
        maxWidth: .infinity, alignment: .leading)
    }.safeAreaInset(edge: .bottom) {
      HStack {
        Button("Cancel") {
          editing = false
          chooseFirst()
        }.keyboardShortcut(.cancelAction)
        Spacer()
        Button(adding ? "Save server" : "Save address") { save(address) }.buttonStyle(
          HarnexitButtonStyle(primary: true)
        )
        .disabled(
          config == nil || file?.manual == true
            || (adding ? duplicate : file?.entries[name] == address))
      }.padding(16).background(Palette.workspace).overlay(alignment: .top) { Divider() }
    }
  }
  func reset() {
    selectedPath = nil
    selectedName = nil
    name = ""
    endpoint = ""
    report = nil
  }
  func save(_ value: String?) {
    guard let home = model.home else { return }
    let current = file
    let key = selectedName ?? name.identifierWithHyphens
    let target = harness
    let adding = selectedName == nil
    model.run {
      if let current {
        guard !adding || current.entries[key] == nil else {
          throw HubError("Select the existing server to edit it.")
        }
        guard let text = try? current.changing(key, to: value) else {
          throw HubError(
            "Automatic editing is unavailable. Use Edit configuration to preserve comments and settings."
          )
        }
        try ContextShare.save(home: home, path: current.id, before: current.original, text: text)
      } else if let value, adding {
        try MCPConfig(target: target, name: key, endpoint: value).create(in: home)
      } else {
        throw HubError("Refresh this workspace before editing.")
      }
    } done: { _ in
      serverQuery = ""
      if value != nil { savedServer = (current?.id ?? target.configurationPath, key) }
      editing = false
      filter = nil
      reset()
      model.message = "Updated MCP configuration."
      model.refresh()
    }
  }
  func test() {
    let address = self.address
    testing = true
    Task {
      let result = await MCPProbe().check(endpoint: address)
      if self.address == address { report = (address, result) }
      testing = false
    }
  }
}
