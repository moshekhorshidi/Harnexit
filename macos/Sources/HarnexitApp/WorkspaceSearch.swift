import HarnexitKit
import OSLog
import SwiftUI

struct ProjectFile: Identifiable {
  enum Target: Hashable {
    case context(ContextKind, String)
    case library(UUID, Bool)
    case harness(Harness, String)
    case server(String, String?)
    case git(String)
    var tab: SectionID {
      switch self {
      case .context(let kind, _): return .context(kind)
      case .library: return .library
      case .harness: return .harnesses
      case .server: return .mcp
      case .git: return .repo
      }
    }
  }
  let name: String
  let path: String
  let target: Target
  var id: Target { target }

  var destination: String {
    switch target {
    case .harness(let harness, _): return "Harnesses · " + harness.rawValue
    case .library(_, true): return "Skill library · Archived"
    case .git(let id) where id.hasPrefix("in:"): return "Git Sync · Incoming"
    case .git: return "Git Sync · Local"
    default: return target.tab.title
    }
  }

  var filename: String {
    let file = (path as NSString).lastPathComponent
    return file.lowercased() == "skill.md"
      ? ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent + "/" + file
      : file
  }

  struct Match: Identifiable {
    let title: String
    let choices: [ProjectFile]
    var id: String { title.lowercased() }
  }
  static func groups(_ files: [ProjectFile], query: String) -> [Match] {
    let matches = query.isEmpty ? files : files.filter { $0.matches(query) }
    let grouped = Dictionary(grouping: matches, by: { $0.filename.lowercased() })
    return grouped.values.compactMap { rows -> Match? in
      guard let first = rows.first else { return nil }
      return Match(
        title: first.filename,
        choices: rows.sorted {
          ($0.path, $0.destination, $0.name) < ($1.path, $1.destination, $1.name)
        })
    }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
  }

  func matches(_ query: String) -> Bool {
    name.matchesSearch(query) || path.matchesSearch(query)
  }

  @MainActor static func index(_ model: Model, servers: [ServerFile]) -> [ProjectFile] {
    builder(model)(servers)
  }

  @MainActor static func builder(_ model: Model) -> @Sendable ([ServerFile]) -> [ProjectFile] {
    let context = model.context
    let library = model.library
    let installations = model.installations
    let repo = model.repo
    return { servers in
      var files = (context?.items ?? []).map { item in
        ProjectFile(name: item.name, path: item.path, target: .context(item.kind, item.id))
      }
      for asset in library?.assets ?? [] {
        files.append(
          ProjectFile(
            name: asset.name, path: asset.name + "/SKILL.md",
            target: .library(asset.id, asset.archived == true)))
      }
      for installation in installations {
        for skill in installation.skills {
          files.append(
            ProjectFile(
              name: skill.name, path: skill.id + "/SKILL.md",
              target: .harness(installation.harness, skill.id)))
        }
      }
      for file in servers {
        for key in file.entries.keys.sorted() {
          files.append(ProjectFile(name: key, path: file.id, target: .server(file.id, key)))
        }
        if file.manual && file.entries.isEmpty {
          files.append(
            ProjectFile(
              name: (file.id as NSString).lastPathComponent, path: file.id,
              target: .server(file.id, nil)))
        }
      }
      for file in repo?.files ?? [] {
        files.append(
          ProjectFile(
            name: (file.path as NSString).lastPathComponent, path: file.path,
            target: .git("file:" + file.path)))
      }
      for file in repo?.incoming ?? [] {
        files.append(
          ProjectFile(
            name: (file.path as NSString).lastPathComponent + " (incoming)", path: file.path,
            target: .git("in:" + file.path)))
      }
      return files
    }
  }
}

struct SearchIndex {
  private static let timing = OSSignposter(
    subsystem: Bundle.main.bundleIdentifier ?? "Harnexit", category: "Search")
  let groups: [ProjectFile.Match]
  // Normalize once. Literal byte matching avoids repeated locale comparisons.
  private let keys: [[Data]]
  init(_ files: [ProjectFile]) {
    let interval = Self.timing.beginInterval("Build index", id: Self.timing.makeSignpostID())
    defer { Self.timing.endInterval("Build index", interval) }
    groups = ProjectFile.groups(files, query: "")
    keys = groups.map { group in
      group.choices.map { Data(($0.name.searchKey + "\n" + $0.path.searchKey).utf8) }
    }
  }
  func results(_ query: String) throws -> [ProjectFile.Match] {
    if query.isEmpty { return groups }
    let interval = Self.timing.beginInterval("Filter index", id: Self.timing.makeSignpostID())
    defer { Self.timing.endInterval("Filter index", interval) }
    let key = Data(query.searchKey.utf8)
    var matches = [ProjectFile.Match]()
    for i in groups.indices {
      if i.isMultiple(of: 128) { try Task.checkCancellation() }
      let group = groups[i]
      let rows = group.choices.indices.compactMap { j -> ProjectFile? in
        let file = group.choices[j]
        return (key.isEmpty ? file.matches(query) : keys[i][j].range(of: key) != nil) ? file : nil
      }
      if !rows.isEmpty { matches.append(.init(title: group.title, choices: rows)) }
    }
    return matches
  }
}

private struct SearchRequest: Equatable {
  let version: Int
  let term: String
}

struct WorkspaceSearch: View {
  @EnvironmentObject var model: Model
  @Binding var query: String
  var focusRequest = 0
  let open: (ProjectFile.Target) -> Void
  @ViewState private var results: [ProjectFile.Match]?
  @ViewState private var displayedTerm = ""
  @ViewState private var choiceLimits: [String: Int] = [:]
  @ViewState private var limit = 50
  @FocusState private var focused: Bool
  var body: some View {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    VStack(alignment: .leading, spacing: 12) {
      TextField("Search workspace files by name or path", text: $query).workspaceField().focused(
        $focused)
      if let matches = results {
        Text(plural(matches.count, "result") + " in this workspace").scaledFont(.callout)
          .foregroundStyle(Palette.detail)
        if matches.isEmpty {
          ContentUnavailableView(
            "No matching files", systemImage: "doc.text.magnifyingglass",
            description: Text(
              "Search the agent files, skills and configurations recognized by Harnexit."))
        } else {
          ScrollView {
            LazyVStack(spacing: 8) {
              ForEach(matches.prefix(limit)) { match in
                VStack(alignment: .leading, spacing: 0) {
                  if match.choices.count > 1 {
                    HStack {
                      Text(match.title).scaledFont(.headline)
                      Spacer()
                      Text("Open in…").scaledFont(.callout).foregroundStyle(Palette.detail)
                    }.padding(12)
                  }
                  let count = choiceLimits[match.id] ?? 8
                  ForEach(match.choices.prefix(count)) { file in
                    if match.choices.count > 1 { Divider() }
                    result(file)
                  }
                  if match.choices.count > count {
                    Button("Show more destinations (\(match.choices.count - count) remaining)") {
                      choiceLimits[match.id] = count + 25
                    }.padding(12)
                  }
                }.background(Palette.surface, in: RoundedRectangle(cornerRadius: 10))
              }
              if matches.count > limit {
                Button("Show more results") { limit += 100 }
              }
            }
          }.id(displayedTerm).disabled(term != displayedTerm)
        }
      } else {
        ProgressView("Finding files…")
      }
    }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .onAppear { focused = true }
      .onChange(of: focusRequest) { _, _ in focused = true }
      .task(id: SearchRequest(version: model.contextVersion, term: term)) {
        await update(term)
      }
  }

  private func update(_ term: String) async {
    guard let home = model.home else {
      results = []
      return
    }
    if model.searchIndex == nil {
      results = nil
      let build = ProjectFile.builder(model)
      model.searchIndex = Task.detached(priority: .userInitiated) {
        SearchIndex(build(ServerFile.discover(home)))
      }
    }
    do {
      if !term.isEmpty { try await Task.sleep(for: .milliseconds(150)) }
      guard let index = await model.searchIndex?.value else { return }
      try Task.checkCancellation()
      let worker = Task.detached(priority: .userInitiated) { try index.results(term) }
      let found = try await withTaskCancellationHandler {
        try await worker.value
      } onCancel: {
        worker.cancel()
      }
      try Task.checkCancellation()
      limit = 50
      choiceLimits = [:]
      displayedTerm = term
      results = found
    } catch { return }
  }
  func result(_ file: ProjectFile) -> some View {
    Button {
      open(file.target)
    } label: {
      HStack(spacing: 12) {
        Image(systemName: file.target.tab.icon).frame(width: 24).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          Text(file.name).scaledFont(.headline).lineLimit(2)
          Text(file.path).scaledFont(.caption, design: .monospaced).foregroundStyle(Palette.detail)
            .lineLimit(2).truncationMode(.middle)
        }
        Spacer()
        Text(file.destination).scaledFont(.callout, weight: .semibold).multilineTextAlignment(
          .trailing)
        Image(systemName: "chevron.right").accessibilityHidden(true)
      }.padding(12).contentShape(Rectangle())
    }.buttonStyle(.plain).textSelection(.disabled).help(
      "Open " + file.path + " in " + file.destination)
  }

}
