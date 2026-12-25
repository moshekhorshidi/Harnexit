import HarnexitKit
import OSLog
import SwiftUI

struct ProjectFile: Identifiable, Equatable {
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

  struct Match: Identifiable, Equatable {
    let title: String
    let choices: [ProjectFile]
    var id: String { title.lowercased() }
  }
  static func precedes(_ a: Self, _ b: Self) -> Bool {
    (a.path, a.destination, a.name) < (b.path, b.destination, b.name)
  }
  static func groups(_ files: [ProjectFile], query: String) -> [Match] {
    let matches = query.isEmpty ? files : files.filter { $0.matches(query) }
    let grouped = Dictionary(grouping: matches, by: { $0.filename.lowercased() })
    return grouped.values.compactMap { rows -> Match? in
      guard let first = rows.first else { return nil }
      return Match(
        title: first.filename,
        choices: rows.sorted(by: precedes))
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
  let reusedGroupCount: Int
  init(_ files: [ProjectFile], previous: SearchIndex? = nil) {
    let interval = Self.timing.beginInterval("Build index", id: Self.timing.makeSignpostID())
    defer { Self.timing.endInterval("Build index", interval) }
    var pending = Dictionary(grouping: files) { $0.filename.lowercased() }
    var retained = [ProjectFile.Match]()
    var cached = [String: [Data]]()
    if let previous {
      for (i, group) in previous.groups.enumerated() {
        if Task.isCancelled { break }
        let id = group.id
        guard let rows = pending[id], rows.first?.filename == group.title,
          rows == group.choices || rows.sorted(by: ProjectFile.precedes) == group.choices
        else { continue }
        pending.removeValue(forKey: id)
        retained.append(group)
        cached[id] = previous.keys[i]
      }
    }
    reusedGroupCount = retained.count
    if !pending.isEmpty {
      retained.append(
        contentsOf: pending.values.map { rows in
          ProjectFile.Match(title: rows[0].filename, choices: rows.sorted(by: ProjectFile.precedes))
        })
      retained.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    groups = retained
    keys = retained.map { group in
      cached[group.id]
        ?? group.choices.map { Data(($0.name.searchKey + "\n" + $0.path.searchKey).utf8) }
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
