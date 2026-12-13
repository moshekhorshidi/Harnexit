import SwiftUI
import AppKit
import HubKit

// Use the property-wrapper form with Command Line Tools SDKs as well as Xcode.
typealias ViewState<Value> = State<Value>

@main struct HubApp: App {
    @StateObject var model = Model()
    var body: some Scene {
        Window("Harness Hub", id: "workspace") {
            Workspace().environmentObject(model).frame(minWidth: 780, minHeight: 510)
        }.defaultSize(width: 1060, height: 700)
    }
}

enum SectionID: String, CaseIterable, Identifiable {
    case harnesses = "Harnesses", library = "Skill library", profiles = "Profiles", mcp = "MCP configuration"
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
                        Image(systemName: "square.stack.3d.up.fill").font(.system(size: 50)).foregroundStyle(.teal)
                        Text("Open your agent workspace").font(.largeTitle.bold())
                        Text("Manage skills for your coding agents, such as Claude Code, Cursor and Codex. Harness Hub keeps reviewed copies and revision history in .harness-hub inside the folder you open.")
                            .foregroundStyle(.secondary).textSelection(.enabled)
                        HStack {
                            Button("Use my home folder") { model.open(FileManager.default.homeDirectoryForCurrentUser) }.buttonStyle(.borderedProminent)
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
                        if model.busy { ProgressView().controlSize(.small); Text("Working…") }
                        else { Text(model.message).textSelection(.enabled) }
                    }.font(.callout).padding(10)
                }
            }
            .navigationTitle(model.home == nil ? "Harness Hub" : (section ?? .harnesses).rawValue)
            .toolbar {
                if let home = model.home {
                    Menu {
                        Button("Export library backup…") {
                            guard let dest = folder(title: "Export backup here") else { return }
                            model.run({ try Library(home: home).backup(to: dest) }) { model.message = "Exported " + $0 }
                        }
                        Button("Restore library backup…") {
                            guard let src = folder(title: "Restore this backup") else { return }
                            model.run({ try Library(home: home).restoreBackup(from: src) }) {
                                model.message = "Library and profiles restored."
                                model.refresh()
                            }
                        }.disabled(model.library?.assets.isEmpty == false)
                    } label: { Label("Library backups", systemImage: "externaldrive") }
                    Button { choose() } label: { Label("Change workspace", systemImage: "folder") }
                    Button { model.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }.keyboardShortcut("r")
                }
            }.disabled(model.busy)
        }
        .sheet(item: $model.review) { review in ReviewView(review: review) }
        .sheet(item: $model.editor) { editor in EditorView(item: editor) }
        .alert("Harness Hub", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
    }
    func choose() { if let url = folder(title: "Open workspace") { model.open(url) } }
    var inventory: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Find a skill", text: $search).textFieldStyle(.roundedBorder).padding([.horizontal, .top])
            List {
                ForEach(model.installations) { item in
                    Section {
                        if !item.present { Text("Skills folder absent").foregroundStyle(.secondary) }
                        else if item.names.isEmpty { Text("No installed skills").foregroundStyle(.secondary) }
                        ForEach(item.names.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }, id: \.self) { name in
                            HStack {
                                Image(systemName: "doc.text").foregroundStyle(.secondary)
                                Text(name).textSelection(.enabled)
                                Spacer()
                                Button("Review import") { model.plan([name], item.harness, false) }
                            }
                        }
                    } header: {
                        HStack { Text(item.harness.name); Spacer(); Text("\(item.names.count) skills") }
                    }
                }
            }
        }
    }
}

struct ReviewView: View {
    @EnvironmentObject var model: Model
    let review: Review
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(review.plans.first?.deploying == true ? "Review sync" : "Review import").font(.title.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(review.plans, id: \.name) { plan in
                        Text(plan.name).font(.headline)
                        let path = [model.home?.path ?? "", plan.harness.skillsPath, plan.name].joined(separator: "/")
                        Text(plan.deploying ? "Library → \(path)" : "\(path) → Library").font(.callout)
                        Text(plan.previous == nil ? "Create new copy" : plan.previous == plan.digest ? "Identical content" : "Replace reviewed revision \(plan.previous!.prefix(10))")
                        Text("\(plan.files.count) entries · \(ByteCountFormatter.string(fromByteCount: Int64(plan.bytes), countStyle: .file))").foregroundStyle(.secondary)
                        ForEach(plan.changes, id: \.self) { Text($0).font(.system(.caption, design: .monospaced)) }
                        Divider()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            HStack { Spacer(); Button("Cancel") { model.review = nil }.keyboardShortcut(.cancelAction)
                Button("Apply reviewed changes") { model.apply(review.plans) }.buttonStyle(.borderedProminent) }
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
            HStack { Spacer(); Button("Cancel") { model.editor = nil }
                Button("Save revision") { model.save(item) }.buttonStyle(.borderedProminent) }
        }.padding(20).frame(width: 650, height: 500).disabled(model.busy)
    }
}

struct LibraryView: View {
    @EnvironmentObject var model: Model
    @ViewState var selected: Asset?
    @ViewState var revision = ""
    var body: some View {
        let assets = (model.library?.assets ?? []).sorted { $0.name < $1.name }
        if assets.isEmpty {
            ContentUnavailableView("Your library is empty", systemImage: "books.vertical", description: Text("Choose Review import next to a skill in Harnesses."))
        } else {
            List(assets) { asset in
                VStack(alignment: .leading, spacing: 9) {
                    Text(asset.name).font(.headline).textSelection(.enabled)
                    Text("\(asset.revisions.count) saved revisions · \(asset.current.prefix(10))").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Edit SKILL.md") { model.edit(asset.name) }
                        Menu("Sync to…") { ForEach(model.installations.map(\.harness)) { h in Button(h.name) { model.plan([asset.name], h, true) } } }
                        Menu("History") { ForEach(asset.revisions.reversed(), id: \.self) { digest in
                            Button(String(digest.prefix(12)) + (digest == asset.current ? " (current)" : "")) {
                                selected = asset; revision = digest
                            }.disabled(digest == asset.current)
                        } }
                    }.fixedSize()
                }.padding(.vertical, 6)
            }.confirmationDialog("Restore this library revision?", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }), presenting: selected) { asset in
                Button("Restore revision") { model.restore(asset, revision) }
            } message: { _ in Text("Installed copies can be updated afterwards with Sync to.") }
        }
    }
}

struct ProfileView: View {
    @EnvironmentObject var model: Model
    @ViewState var name = ""
    @ViewState var selected = Set<UUID>()
    @ViewState var target: Harness.ID?
    var body: some View {
        let assets = model.library?.assets ?? []
        let profiles = model.library?.profiles ?? [:]
        let harnesses = model.installations.map(\.harness)
        let destination = harnesses.first { $0.id == target } ?? harnesses.first
        Form {
            Section("Create a skill profile") {
                TextField("Profile name", text: $name)
                ForEach(assets) { asset in
                    Toggle(asset.name, isOn: Binding(get: { selected.contains(asset.id) }, set: { on in
                        if on { selected.insert(asset.id) } else { selected.remove(asset.id) }
                    }))
                }
                Button("Save profile") { model.profile(name, selected) }.disabled(selected.isEmpty || name.isEmpty || profiles[name] != nil)
            }
            Section("Saved profiles") {
                Picker("Sync destination", selection: Binding(get: { destination?.id }, set: { target = $0 })) {
                    ForEach(harnesses) { Text($0.name).tag(Optional($0.id)) }
                }
                ForEach(profiles.keys.sorted(), id: \.self) { key in
                    HStack { Text(key); Spacer()
                        Button("Review sync") {
                            guard let destination else { return }
                            model.plan(assets.filter { profiles[key]?.contains($0.id) == true }.map(\.name), destination, true)
                        }.disabled(destination == nil)
                    }
                }
            }
        }.formStyle(.grouped)
    }
}

struct MCPView: View {
    @EnvironmentObject var model: Model
    @ViewState var target = MCPTarget.claude
    @ViewState var name = ""
    @ViewState var endpoint = ""
    var body: some View {
        let config = try? MCPConfig(target: target, name: name, endpoint: endpoint)
        Form {
            Section("Project HTTP server") {
                Picker("Harness", selection: $target) { ForEach(MCPTarget.allCases) { Text($0.rawValue).tag($0) } }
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
                            model.run({ try config.create(in: project) }) { model.message = "Created \(config.relativePath) in \(project.lastPathComponent)." }
                        }
                    }
                }
            } else { Text("Enter a server name and HTTPS endpoint to preview the configuration.").foregroundStyle(.secondary) }
        }.formStyle(.grouped)
    }
}
