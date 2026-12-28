import Darwin
import Foundation
import SkillInventory

/// Only immutable reviewed data crosses from the source into the workspace.
public struct WorkspaceImport: Sendable {
  public struct Item: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let kind: ContextKind?
    public let destination: String
    public let files: [String]
    public let warnings: [String]
    let bundle: BundleData?
    let document: String?

    public func preview(_ file: String) -> String {
      if let document { return revealingHidden(document) }
      guard let data = bundle?.entries.first(where: { $0.path == file })?.data,
        let text = String(data: data, encoding: .utf8), !text.contains("\0")
      else { return "Binary file. Inspect the original before installing." }
      return revealingHidden(text)
    }
  }

  public let home: URL
  public let source: String
  public let items: [Item]
  public let issues: [String]

  static func repository(_ input: String) throws -> String {
    let address = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard
      address.range(
        of: #"\Ahttps://github\.com/[A-Za-z0-9_-]{1,100}/[A-Za-z0-9_.-]{1,120}/?\z"#,
        options: .regularExpression) != nil,
      let last = address.split(separator: "/").last, last != ".", last != ".."
    else {
      throw HubError("Use a public repository URL such as https://github.com/owner/repository.")
    }
    return address
  }

  public static func github(_ input: String, home: URL, cancellation: GitCancellation) throws
    -> Self
  {
    let url = try repository(input)
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(
      at: tmp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: tmp) }
    let git = Git(root: tmp, cancellation: cancellation)
    _ = try git.run(
      [
        "-c", "http.followRedirects=false", "clone", "--depth=1", "--single-branch",
        "--no-tags", "--no-recurse-submodules", "--", url, "source",
      ], timeout: 120,
      environment: [
        "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "GIT_ALLOW_PROTOCOL": "https",
        "GIT_LFS_SKIP_SMUDGE": "1",
      ])
    let checkout = tmp.appendingPathComponent("source")
    let revision = try git.run(
      ["-C", "source", "rev-parse", "--verify", "HEAD"],
      environment: ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"])
    let ref = String(decoding: revision, as: UTF8.self).trimmingCharacters(in: .newlines)
    return try scan(checkout, home: home, source: url + " · " + ref, cancellation: cancellation)
  }

  public static func createSkill(name: String, summary: String, body: String, home: URL) throws
    -> Self
  {
    guard name.range(of: #"\A[a-z0-9]+(-[a-z0-9]+)*\z"#, options: .regularExpression) != nil,
      !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      !summary.contains(where: { $0.isNewline }),
      !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      throw HubError(
        "Use a lowercase skill name with hyphens, a one-line description and instructions.")
    }
    let text = try ContextShare.join([("name", name), ("description", summary)], body)
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(
      at: tmp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: tmp) }
    try Directory(home: tmp).writeNew("SKILL.md", Data(text.utf8))
    return try scan(tmp, home: home, source: "New skill")
  }

  public static func scan(
    _ folder: URL, home: URL, source: String? = nil,
    cancellation: GitCancellation = GitCancellation()
  ) throws -> Self {
    if cancellation.isCancelled { throw CancellationError() }
    let root = try Directory(home: folder)
    let target = try Directory(home: home)
    var items = [Item]()
    var issues = [String]()
    let existing = try ContextShare.fileData(
      target, Library.vaultName(in: target) + "/library.json", limit: 8_388_608)
    let library = try existing.map { try JSONDecoder().decode(LibraryState.self, from: $0) }
    let occupied = Set(
      ((library?.assets ?? []).map(\.name) + (library?.trash ?? []).map { $0.asset.name }).map {
        $0.lowercased()
      })
    var remaining = 32 * 1024 * 1024
    var inspected = 0
    var seen = Set<String>()
    func reserve(_ size: Int) throws {
      guard size <= remaining else {
        throw HubError("Import exceeds 32 MiB. Choose a smaller folder.")
      }
      remaining -= size
    }
    func check() throws {
      if cancellation.isCancelled { throw CancellationError() }
      inspected += 1
      guard inspected <= 512 else {
        throw HubError("Too many items. Choose a smaller source folder.")
      }
    }
    func skill(_ directory: Directory, path: String) throws {
      try check()
      do {
        let bundle = try BundleData(directory, omitRootGit: path == "SKILL.md").importable
        let data = bundle.entries.first { $0.path == "SKILL.md" }?.data
        guard let data, let text = String(data: data, encoding: .utf8),
          let name = try ContextShare.split(text).fields["name"] as? String
        else { throw HubError("SKILL.md needs a name.") }
        try validateDocument(data, name: name)
        guard !occupied.contains(name.lowercased()) else {
          throw HubError("A skill named " + name + " already exists in the library or Trash.")
        }
        var warnings = [String]()
        var files = [String]()
        for entry in bundle.entries {
          guard let bytes = entry.data else { continue }
          try reserve(bytes.count)
          guard
            !entry.path.split(separator: "/").contains(where: {
              [".harnexit", ".harnex", ".harness-hub", ".git"].contains($0.lowercased())
            })
          else {
            throw HubError("This bundle contains private workspace metadata.")
          }
          try ShareSafety.inspect(bytes, location: entry.path)
          files.append(entry.path)
          if entry.executable || entry.path.hasPrefix("scripts/")
            || ["py", "sh", "js", "ts", "rb", "ps1"].contains(
              (entry.path as NSString).pathExtension.lowercased())
          {
            warnings.append("Review script: " + revealingHidden(entry.path))
          }
        }
        guard seen.insert("skill:" + name).inserted else {
          throw HubError("Duplicate skill name: " + name)
        }
        items.append(
          Item(
            id: path, title: name, kind: nil, destination: "Skill library",
            files: ["SKILL.md"] + files.filter { $0 != "SKILL.md" }.sorted(), warnings: warnings,
            bundle: bundle, document: nil))
      } catch { issues.append(revealingHidden(path) + " · " + error.localizedDescription) }
    }
    // A repository can itself be a skill. Exclude only the checkout metadata at its root.
    if try root.info("SKILL.md") != nil {
      try skill(root, path: "SKILL.md")
    } else {
      let roots = ["skills"] + SkillRoot.allCases.map { $0.rawValue + "/skills" }
      func directory(_ path: String) throws -> Directory? {
        var current = root
        for component in path.split(separator: "/").map(String.init) {
          guard try current.info(component) != nil else { return nil }
          current = try current.child(component)
        }
        return current
      }
      for path in [""] + roots {
        if cancellation.isCancelled { throw CancellationError() }
        do {
          guard let parent = try directory(path) else { continue }
          for name in try parent.names(limit: 4096).sorted() where !name.hasPrefix(".") {
            if cancellation.isCancelled { throw CancellationError() }
            guard try parent.info(name).map({ $0.st_mode & S_IFMT }) == S_IFDIR else { continue }
            let child = try parent.child(name)
            if try child.info("SKILL.md") != nil {
              try skill(child, path: (path.isEmpty ? "" : path + "/") + name + "/SKILL.md")
            }
          }
        } catch is CancellationError { throw CancellationError() } catch {
          issues.append(path + " · " + error.localizedDescription)
        }
      }
      let context = try discoverContext(home: folder)
      issues += context.issues.map { revealingHidden($0.path) + " · " + $0.message }
      let scope = ContextShare.userScope(home)
      for item in context.items
      where ContextShare.sharable(item.kind) && item.section == nil && !item.linked {
        try check()
        let path = item.path
        guard seen.insert(path).inserted else { continue }
        do {
          let filename = (path as NSString).lastPathComponent
          let name = (filename as NSString).deletingPathExtension
          let destinations = ContextShare.destinations(
            kind: item.kind, name: name, userScope: scope)
          guard destinations.contains(where: { $0.path == path }) else {
            throw HubError("No matching destination in this workspace.")
          }
          guard try ContextShare.fileData(target, path, limit: 4_194_304) == nil else {
            throw HubError("Already exists. No overwrite.")
          }
          guard let text = try ContextShare.read(home: folder, path: path) else {
            throw HubError("Missing file.")
          }
          try reserve(text.utf8.count)
          try ContextShare.validate(path: path, text: text)
          try ShareSafety.check(text, location: path)
          items.append(
            Item(
              id: path, title: filename, kind: item.kind, destination: path, files: [path],
              warnings: [], bundle: nil, document: text))
        } catch { issues.append(revealingHidden(path) + " · " + error.localizedDescription) }
      }
    }
    if cancellation.isCancelled { throw CancellationError() }
    return Self(home: home, source: source ?? folder.path, items: items, issues: issues)
  }

  public struct Result: Sendable {
    public var skills = [String]()
    public var paths = [String]()
    public var failures = [String]()
  }

  public func apply(_ selection: Set<String>) -> Result {
    var result = Result()
    for item in items where selection.contains(item.id) {
      do {
        if let bundle = item.bundle {
          try Library(home: home).addExternal(bundle, name: item.title)
          result.skills.append(item.title)
        } else if let text = item.document {
          try ContextShare.save(home: home, path: item.destination, before: nil, text: text)
          result.paths.append(item.destination)
        }
      } catch { result.failures.append(item.title + " · " + error.localizedDescription) }
    }
    return result
  }
}
