import AppKit
import HarnexitKit
import SwiftUI

struct MCPView: View {
  @EnvironmentObject var model: Model
  @ViewState var harness = MCPTarget.claude
  @ViewState var name = ""
  @ViewState var endpoint = ""
  @ViewState var testing = false
  @ViewState var report: (endpoint: String, result: MCPConnectionReport)?
  @ViewState var files: [ServerFile] = []
  @ViewState var unlisted: [String] = []
  @ViewState var filter: MCPTarget?
  @ViewState var selectedPath: String?
  @ViewState var selectedName: String?
  struct Removal {
    let home: URL
    let file: ServerFile
    let name: String
  }
  @ViewState var removal: Removal?
  var availableTargets: [MCPTarget] {
    model.home.map { MCPTarget.available(in: $0) } ?? []
  }
  @ViewState var syncPlan: MCPSync?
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
  var unsaved: Bool {
    editing
      && (name != (selectedName ?? "") || endpoint != (file?.entries[selectedName ?? ""] ?? ""))
  }
  var body: some View {
    Group {
      if editing {
        editor
      } else if !loaded && files.isEmpty {
        ProgressView("Finding servers…")
      } else if configured.isEmpty {
        VStack(spacing: 0) {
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
          unlistedFiles.padding(24)
        }
      } else {
        browser
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .onChange(of: unsaved, initial: true) { _, value in model.dirtyServer = value }
      .onDisappear { model.dirtyServer = false }
      .task(id: model.contextVersion) {
        guard let home = model.home else {
          loaded = true
          return
        }
        let (list, others) = await Task.detached {
          (ServerFile.discover(home), ServerFile.unlisted(in: home))
        }.value
        if !Task.isCancelled && !editing {
          files = list
          unlisted = others
          loaded = true
          do {
            if model.startAddingServer {
              model.startAddingServer = false
              begin()
            } else if let initialServer,
              let item = configured.first(where: { $0.id == initialServer.path })
            {
              choose(item, initialServer.name)
            } else if let savedServer, let item = list.first(where: { $0.id == savedServer.path }),
              item.entries[savedServer.name] != nil
            {
              choose(item, savedServer.name)
            } else if let item = Self.retainedSelection(
              visible, path: selectedPath, name: selectedName)
            {
              choose(item, selectedName)
            } else {
              chooseFirst()
            }
            initialServer = nil
            savedServer = nil
          }
        }
      }
      .sheet(item: $syncPlan) { plan in
        MCPSyncSheet(plan: plan) {
          savedServer = (plan.source, plan.name)
          model.refresh(localOnly: true)
        }
      }
      .confirmationDialog(
        "Move this server to Trash?",
        isPresented: Binding(
          get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal
      ) { request in
        Button("Move to Trash", role: .destructive) {
          guard model.home == request.home else { return }
          model.changeLibrary(done: "Moved " + request.name + " to Trash.") {
            try $0.trashServer(request.file, name: request.name)
          }
        }
        Button("Cancel", role: .cancel) {}
      } message: { request in
        Text(
          verbatim:
            "Remove \(request.name) from \(request.file.id) for \(request.file.readers)? Other servers stay in place. Restore it from Trash."
        )
      }
  }

  static func retainedSelection(_ files: [ServerFile], path: String?, name: String?) -> ServerFile?
  {
    guard let item = files.first(where: { $0.id == path }) else { return nil }
    if let name { return item.entries[name] == nil ? nil : item }
    return item.entries.isEmpty ? item : nil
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
    if report?.endpoint != endpoint { report = nil }
  }
  func begin(example: Bool = false) {
    reset()
    let preferred: MCPTarget = example ? .claude : filter ?? .claude
    harness = availableTargets.contains(preferred) ? preferred : .codex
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
          ForEach(availableTargets) { Text($0.rawValue).tag(Optional($0)) }
        }.workspacePicker().labelsHidden().onChange(of: filter) { _, _ in chooseFirst() }
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 6) {
            if visible.isEmpty { Text("No matching servers").foregroundStyle(Palette.detail) }
            ForEach(serverRows) { row in entry(row.file, row.key) }
          }
        }
        unlistedFiles
      }.padding(16).frame(
        minWidth: 190, idealWidth: 245, maxWidth: 285, maxHeight: .infinity, alignment: .top
      ).background(Palette.surface)
      Divider()
      VStack(spacing: 0) {
        ScrollView {
          serverDetails.frame(maxWidth: 760, alignment: .leading).padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        Divider()
        Button {
          begin(example: true)
        } label: {
          Label("Try Microsoft Learn example…", systemImage: "lightbulb")
        }
        .buttonStyle(HarnexitButtonStyle())
        .help("Fill in a sample server without saving it.")
        .padding(.vertical, 9)
        .padding(.horizontal, 24).frame(maxWidth: .infinity, alignment: .leading)
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  /// Names files the list leaves out, so their servers don't seem to be gone.
  @ViewBuilder var unlistedFiles: some View {
    if !unlisted.isEmpty {
      VStack(alignment: .leading, spacing: 6) {
        Text("Also in your home folder").scaledFont(.caption, weight: .bold)
        Text(
          "Harnexit manages these project files only when you open a project. You can still edit them."
        ).scaledFont(.caption).foregroundStyle(Palette.detail)
          .fixedSize(horizontal: false, vertical: true)
        ForEach(unlisted, id: \.self) { path in
          Button(path) { model.editFile(path) }
            .buttonStyle(.link).accessibilityLabel("Edit " + path)
        }
      }
    }
  }

  @ViewBuilder var serverDetails: some View {
    VStack(alignment: .leading, spacing: 20) {
      if let item = file, selectedPath != nil {
        VStack(alignment: .leading, spacing: 6) {
          Label(selectedName ?? item.target.rawValue, systemImage: "server.rack")
            .scaledFont(.title, weight: .bold)
          Text("Used by " + item.readers).foregroundStyle(Palette.detail)
        }
        if selectedName != nil {
          if !endpoint.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
              Text("Server address").scaledFont(.headline)
              Text(endpoint).textSelection(.enabled).foregroundStyle(Palette.detail)
              if !item.manual {
                ActionRow {
                  Button("Sync to…") { planSync(item) }
                    .buttonStyle(HarnexitButtonStyle(primary: true)).disabled(model.busy)
                  Button("Edit address…") { editing = true }
                }
              }
              Divider()
              connection
            }.flowPanel()
          } else {
            Label("Local or custom server", systemImage: "terminal").scaledFont(.headline)
            Text(
              "Harnexit only tests HTTPS addresses. Edit the configuration file to manage this server."
            )
          }
        } else {
          Text(
            item.manual
              ? "Harnexit couldn’t read this configuration safely. Open the file to review it."
              : "No servers are configured in this file. Add a server to give your harness access to external tools."
          )
          .fixedSize(horizontal: false, vertical: true)
        }
        configuration(item)

      } else {
        Text(visible.isEmpty ? "No servers for this harness" : "Choose a server").scaledFont(
          .title2, weight: .bold)
        Text("Select a server to check its connection or add a new one.")
      }
    }
  }

  private struct ServerRow: Identifiable {
    let file: ServerFile
    let key: String?
    var id: String { file.id + "\u{0}" + (key ?? "") }
  }
  private var serverRows: [ServerRow] {
    visible.flatMap { file -> [ServerRow] in
      if file.entries.isEmpty { return [ServerRow(file: file, key: nil)] }
      return matchingKeys(file).map { ServerRow(file: file, key: $0) }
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
  func configuration(_ item: ServerFile) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Configuration file").scaledFont(.headline)
      Label(item.id, systemImage: "doc.text").textSelection(.enabled).foregroundStyle(
        Palette.detail)
      ActionRow {
        Button("Edit configuration…") { model.editFile(item.id) }
        Button("Show in Finder") {
          if let home = model.home {
            NSWorkspace.shared.activateFileViewerSelecting([home.appendingPathComponent(item.id)])
          }
        }
        if selectedName != nil && !item.manual {
          Button(role: .destructive) {
            if let home = model.home, let selectedName {
              removal = Removal(home: home, file: item, name: selectedName)
            }
          } label: {
            Label("Move to Trash…", systemImage: "trash")
          }
        }
      }
    }.flowPanel()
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
        HarnexitButtonStyle(primary: false)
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
          if availableTargets.count < MCPTarget.allCases.count {
            Text(
              "Home folder: only Codex and Cursor are supported here. Open a project for other harnesses."
            )
          }
          Picker("Harness", selection: $harness) {
            ForEach(availableTargets) { Text($0.rawValue).tag($0) }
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
            let action = adding ? "Add" : "Update"
            let path = file?.id ?? config.relativePath
            Text(verbatim: "\(action) \(key) in \(path).")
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
          guard model.allowDiscard() else { return }
          editing = false
          chooseFirst()
          model.refresh(localOnly: true)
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
  func save(_ value: String) {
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
      } else if adding {
        try MCPConfig(target: target, name: key, endpoint: value).create(in: home)
      } else {
        throw HubError("Refresh this workspace before editing.")
      }
    } done: { _ in
      serverQuery = ""
      savedServer = (current?.id ?? target.configurationPath, key)
      editing = false
      filter = nil
      reset()
      model.message = "Updated MCP configuration."
      model.refresh()
    }
  }
  func planSync(_ item: ServerFile) {
    guard let home = model.home, let key = selectedName else { return }
    model.run(
      {
        try MCPSync(home: home, file: item, name: key)
      }, label: "Review MCP destinations", done: { plan in syncPlan = plan }
    )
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
