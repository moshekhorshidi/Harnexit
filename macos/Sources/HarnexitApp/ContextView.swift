import AppKit
import HarnexitKit
import SwiftUI
import UniformTypeIdentifiers

extension ContextKind {
  var icon: String {
    switch self {
    case .instructions: return "doc.text"
    case .subagents: return "person.2"
    case .hooks: return "bolt"
    case .rules: return "list.bullet.rectangle"
    case .commands: return "command"
    case .plugins: return "puzzlepiece.extension"
    case .memory: return "brain"
    case .permissions: return "lock.shield"
    case .scripts: return "terminal"
    case .assets: return "photo.on.rectangle"
    case .references: return "book.closed"
    }
  }
}

extension ContextItem {
  var readerNames: String { readers.map(\.rawValue).joined(separator: ", ") }
  /// About four characters per token, the usual estimate for English text.
  var tokens: String? {
    guard let bytes, !isFolder, section == nil else { return nil }
    let count = max(1, bytes / 4)
    return count >= 1000
      ? String(format: "≈ %.1fk tokens", Double(count) / 1000) : "≈ \(count) tokens"
  }
}

struct ContextView: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  let kind: ContextKind
  @ViewState var selection: ContextItem.ID?
  @ViewState var browsing = false
  @ViewState var search = ""

  var body: some View {
    let all = model.context?.items.filter { $0.kind == kind } ?? []
    let items = all.filter { item in
      (model.contextTool.map(item.readers.contains) ?? true)
        && (search.isEmpty || item.name.matchesSearch(search)
          || item.path.matchesSearch(search))
    }
    let groups = Dictionary(grouping: items, by: \.readerNames).sorted { $0.key < $1.key }
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(kind.summary).scaledFont(.callout).foregroundStyle(Palette.detail)
        Spacer()
        if ContextShare.sharable(kind), let home = model.home {
          Button("Browse templates") { browsing = true }.sheet(isPresented: $browsing) {
            TemplateBrowser(kind: kind, home: home)
          }
          if kind == .subagents {
            Button("New subagent") { browsing = true }.buttonStyle(
              HarnexitButtonStyle(primary: true))
          }
          NewContextMenu(kind: kind, home: home, existing: Set(all.map(\.path)))
        }
      }.padding([.horizontal, .top])
      if let issues = model.context?.issues, !issues.isEmpty {
        DisclosureGroup {
          ScrollView {
            VStack(alignment: .leading) {
              ForEach(issues, id: \.self) { issue in
                Text(issue.path + " · " + issue.message).scaledFont(.callout)
              }
            }.frame(maxWidth: .infinity, alignment: .leading)
          }.frame(maxHeight: 100)
        } label: {
          Label(
            "Some workspace files could not be scanned (\(issues.count))",
            systemImage: "exclamationmark.triangle"
          )
          .scaledFont(.callout).foregroundStyle(Palette.warningInk)
        }.padding(.horizontal)
      }
      if all.isEmpty {
        ContextLocations(kind: kind)
      } else {
        HStack {
          TextField("Filter by name or path", text: $search).workspaceField()
          Picker("Read by", selection: $model.contextTool) {
            Text("All harnesses").tag(Harness?.none)
            ForEach(Harness.allCases) { Text($0.rawValue).tag(Harness?.some($0)) }
          }.workspacePicker().frame(maxWidth: 260 * display.sheetScale)
        }.padding(.horizontal)
        HSplitView {
          WorkspaceChoices(ids: groups.flatMap { $0.value.map(\.id) }, selection: $selection) {
            ForEach(groups, id: \.key) { group in
              Section(group.key.isEmpty ? "Not read by any tool" : "Read by " + group.key) {
                ForEach(group.value) { item in row(item).id(item.id) }
              }
            }
          }
          .padding(.horizontal, 10)
          // A click selects the row; ⌘C copies the selected item's path.
          .textSelection(.disabled)
          .onCopyCommand {
            guard let item = items.first(where: { $0.id == selection }) else { return [] }
            return [NSItemProvider(object: item.path as NSString)]
          }
          .frame(minWidth: 260 * display.sheetScale, idealWidth: 340 * display.sheetScale)
          Group {
            if let item = items.first(where: { $0.id == selection }) {
              ContextDetail(item: item).id((model.home?.path ?? "") + item.id)
            } else {
              ContentUnavailableView(
                items.isEmpty ? "Nothing matches" : "Select an item",
                systemImage: kind.icon,
                description: Text(
                  items.isEmpty
                    ? "Change the filter or choose All tools."
                    : "\(items.count) \(kind.title.lowercased()) found in this folder."))
            }
          }.frame(minWidth: 340 * display.sheetScale, maxWidth: .infinity, maxHeight: .infinity)
        }
      }
    }
  }

  func row(_ item: ContextItem) -> some View {
    let selected = selection == item.id
    return WorkspaceChoice(
      selected: selected, icon: "doc.text", action: { selection = item.id },
      content: {
        VStack(alignment: .leading, spacing: 3) {
          HStack {
            Text(item.name).scaledFont(.headline).lineLimit(1)
            if item.linked {
              Image(systemName: "link").foregroundStyle(selected ? Palette.ink : Palette.detail)
            }
            Spacer()
            if let tokens = item.tokens {
              Text(tokens).scaledFont(.caption).foregroundStyle(
                selected ? Palette.ink : Palette.detail)
            }
          }
          if !item.detail.isEmpty {
            Text(item.detail).scaledFont(.caption).foregroundStyle(
              selected ? Palette.ink : Palette.detail
            ).lineLimit(2)
          }
          Text(item.path).font(display.pathFont).foregroundStyle(
            selected ? Palette.ink : Palette.detail
          )
          .lineLimit(1).truncationMode(.middle)
        }
      })
  }
}

/// Where each tool keeps this kind, shown when the folder has none.
struct ContextLocations: View {
  @Environment(\.display) var display
  let kind: ContextKind
  var body: some View {
    let sources = ContextSource.all.filter { $0.kind == kind }
    let tools = Harness.allCases.filter { tool in sources.contains { $0.readers.contains(tool) } }
    let missing = Harness.allCases.filter { !tools.contains($0) }
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Label("No \(kind.title.lowercased()) in this folder", systemImage: kind.icon)
          .scaledFont(.title3, weight: .semibold)
        if let folder = kind.skillFolder {
          Text(
            "Harnexit looks inside every skill it finds under Harnesses, in its \(folder)/ folder."
          ).scaledFont(.body)
        } else {
          Text("Harnexit looks in these places, relative to the open folder:").scaledFont(.body)
          ForEach(sources, id: \.pattern) { source in
            HStack(alignment: .firstTextBaseline) {
              Text(source.pattern).font(display.pathFont)
              Spacer()
              Text(source.readers.map(\.rawValue).joined(separator: ", "))
                .scaledFont(.caption).foregroundStyle(Palette.detail)
            }.groupedRow()
          }
        }
        if !missing.isEmpty, kind.skillFolder == nil {
          Text(
            "No documented file location in: " + missing.map(\.rawValue).joined(separator: ", ")
              + ". These tools keep this in their app settings, or don't have it."
          ).scaledFont(.caption).foregroundStyle(Palette.detail)
        }
      }.padding().frame(maxWidth: 760, alignment: .leading)
    }.textSelection(.enabled)
  }
}

struct ContextDetail: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  let item: ContextItem
  @ViewState var text: String?
  @ViewState var duplicating = false
  @ViewState var problem: String?

  var body: some View {
    let url = model.home.map { $0.appendingPathComponent(item.path) }
    let targets = ContextShare.targets(
      for: item, userScope: model.home.map(ContextShare.userScope) ?? false)
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Text(item.name).scaledFont(.title2, weight: .bold)
        Text(item.path + (item.section.map { " · " + $0 } ?? "")).font(display.pathFont)
          .foregroundStyle(Palette.detail)
        LabeledContent("Read by") {
          Text(
            item.readers.isEmpty
              ? "No tool, because another file takes its place." : item.readerNames)
        }.scaledFont(.callout)
        if let tokens = item.tokens {
          LabeledContent("Size") {
            Text(
              ByteCountFormatter.string(fromByteCount: Int64(item.bytes ?? 0), countStyle: .file)
                + " · " + tokens)
          }.scaledFont(.callout)
        }
        if let note = item.note {
          Label(note, systemImage: "info.circle").scaledFont(.callout)
            .foregroundStyle(Palette.warningInk).padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.warning, in: RoundedRectangle(cornerRadius: 8))
        }
        if item.kind == .subagents, let text {
          if let info = try? Templates.inspect(text, path: item.path) {
            Text(info.fields["description"] ?? "Missing description")
            LabeledContent("Model", value: info.fields["model"] ?? "Inherit")
            LabeledContent("Tools and permissions", value: info.access)
            LabeledContent(
              "Status",
              value: (info.fields["description"] ?? "").isEmpty || info.body.isEmpty
                ? "Incomplete" : "Parsed")
            if !item.linked, text.utf8.count < 262144,
              (try? Templates.replacingPrompt(in: text, path: item.path, with: info.body)) == text
            {
              Button("Edit instructions") {
                model.fileProblem = nil
                model.fileEditor = FileEditor(
                  path: item.path, before: text, text: info.body, promptOnly: true)
              }
            }
            Text("Instructions").bold()
            Text(verbatim: revealingHidden(info.body))
          } else {
            Text("Invalid or advanced configuration. Review in the raw editor.").foregroundStyle(
              Palette.warningInk)
          }
        }
        ActionRow {
          if item.kind == .subagents, !item.linked, let home = model.home {
            Button("Duplicate") { duplicating = true }.sheet(isPresented: $duplicating) {
              TemplateBrowser(kind: .subagents, home: home, source: item, name: "")
            }
          }
          if !item.linked, !item.isFolder, ContextShare.editable(item.path) {
            Button {
              model.editFile(item.path)
            } label: {
              Text(
                item.kind == .subagents
                  ? "Edit raw file" : item.section == nil ? "Edit" : "Edit file"
              ).scaledFont(.body)
            }.buttonStyle(HarnexitButtonStyle(primary: true))
              .help("Edit in Harnexit. The format is checked before saving.")
          }
          if !item.linked, !item.isFolder, let url {
            Button("Open in Editor") { openInEditor(url) }
              .help("Opens the file in your text editor. Nothing is run.")
          }
          if let url {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
          }
          if !targets.isEmpty {
            Menu {
              ForEach(targets) { target in
                Button(target.title) { model.share(item, to: target) }
              }
            } label: {
              Text("Copy to…").font(display.font(.body)).dropdownLabel()
            }.help("Convert this file for another tool. You review the result before it's written.")
          }
        }
        if ContextShare.sharable(item.kind), targets.isEmpty, !item.linked {
          Text(
            item.path.hasSuffix(".toml")
              ? "No available TOML conversion."
              : "This item can't be copied to another tool."
          ).scaledFont(.caption).foregroundStyle(Palette.detail)
        }
        if let problem {
          Label(problem, systemImage: "exclamationmark.triangle").scaledFont(.callout)
            .foregroundStyle(Palette.detail)
        } else if let text {
          if item.kind == .subagents { Text("Configuration file").bold() }
          Text(verbatim: text.isEmpty ? "Empty" : revealingHidden(text)).codePreview()
        } else {
          ProgressView().controlSize(.small)
        }
      }.padding().frame(maxWidth: .infinity, alignment: .leading)
    }
    .textSelection(.enabled)
    .task(id: item.id + "\(model.contextVersion)") { await load() }
  }

  func load() async {
    problem = nil
    guard let home = model.home else { return }
    let item = item
    let result = await Task.detached { Result { try contextPreview(home: home, item: item) } }.value
    guard !Task.isCancelled else { return }
    switch result {
    case .success(let value): text = value
    case .failure(let error):
      text = nil
      problem = error.localizedDescription
    }
  }

  /// Opens with the default text editor, so a script is shown, never run.
  func openInEditor(_ url: URL) {
    guard let editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText) else {
      NSWorkspace.shared.activateFileViewerSelecting([url])
      return
    }
    NSWorkspace.shared.open(
      [url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
  }
}

struct ShareReviewView: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  @ViewState var showingPreview = true
  let plan: ContextShare.Plan
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Review copy").scaledFont(.title, weight: .bold)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          Text(plan.item.path + " → " + plan.target.path).font(
            display.monospacedPaths
              ? display.font(.callout, design: .monospaced) : display.font(.callout)
          ).foregroundStyle(Palette.accent)
          Text("Read by " + plan.target.readers.map(\.rawValue).joined(separator: ", "))
            .scaledFont(.caption)
          Text(
            plan.unchanged
              ? "The destination already has exactly this content."
              : plan.before == nil
                ? "Creates a new file."
                : "Replaces the current file. Harnexit keeps the previous version in its vault, under replaced/."
          )
          ForEach(plan.notes, id: \.self) { note in
            Label(note, systemImage: "exclamationmark.triangle")
              .foregroundStyle(Palette.warningInk).padding(10)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(Palette.warning, in: RoundedRectangle(cornerRadius: 8))
          }
          if plan.item.kind == .subagents {
            DisclosureGroup("Source configuration") {
              Text(verbatim: revealingHidden(plan.source)).codePreview()
            }
            DisclosureGroup("Converted configuration") {
              Text(verbatim: revealingHidden(plan.text)).codePreview()
            }
          }
          if plan.before == nil {
            DisclosureGroup("New file", isExpanded: $showingPreview) {
              Text(verbatim: revealingHidden(plan.text)).codePreview()
            }
          } else if let change = plan.change {
            DisclosureGroup("Changes", isExpanded: $showingPreview) { Text(change).codePreview() }
          } else if !plan.unchanged {
            Text("The change is too large to preview. Open both files to compare them.")
              .foregroundStyle(Palette.detail)
          }
        }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
      }
      HStack {
        Spacer()
        Button("Cancel") { model.sharePlan = nil }.keyboardShortcut(.cancelAction)
        Button {
          model.applyShare(plan)
        } label: {
          Text(plan.before == nil ? "Create file" : "Replace file").scaledFont(.body)
        }.buttonStyle(HarnexitButtonStyle(primary: true)).disabled(plan.unchanged)
      }
    }.padding(24).workspaceSheet()
  }
}

private struct NewContextMenu: View {
  @EnvironmentObject private var model: Model
  let kind: ContextKind
  let home: URL
  let existing: Set<String>
  @ViewState private var destination: ContextShare.Target?
  @ViewState private var name = ""

  var body: some View {
    let user = ContextShare.userScope(home)
    let choices = ContextShare.destinations(kind: kind, name: "name", userScope: user)
      .filter { !existing.contains($0.path) }
    if !choices.isEmpty {
      Menu {
        ForEach(choices) { choice in
          Button(choice.title) {
            if kind == .instructions {
              create(choice.path)
            } else {
              name = ""
              destination = choice
            }
          }
        }
      } label: {
        Text(kind == .subagents ? "Raw file…" : "New…").dropdownLabel()
      }.fixedSize().accessibilityLabel("New file")
        .alert(
          "Name the file",
          isPresented: Binding(
            get: { destination != nil }, set: { if !$0 { destination = nil } }
          ), presenting: destination
        ) { choice in
          let path = Self.path(for: choice, name: name)
          TextField("Name without extension", text: $name)
          Button("Cancel", role: .cancel) {}
          Button("Continue") { if let path { create(path) } }.disabled(path == nil)
        } message: { choice in
          Text(
            "Spaces become hyphens. Use letters, numbers, hyphens or underscores. Harnexit adds the extension for \(choice.path)."
          )
        }
    }
  }

  static func path(for choice: ContextShare.Target, name: String) -> String? {
    let name = name.identifierWithHyphens
    guard (1...64).contains(name.utf8.count),
      name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    else { return nil }
    return choice.path.replacingOccurrences(of: "/name.", with: "/\(name).")
  }

  private func create(_ path: String) {
    model.editFile(path, creating: true)
  }
}
