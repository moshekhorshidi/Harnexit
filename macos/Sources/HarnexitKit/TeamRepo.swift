import Darwin
import Foundation
import SkillInventory

/// Agent context in a team's Git repository: which agent files changed here,
/// which changed on the team's branch, and sharing a change as a branch for a
/// pull request. Only agent files are ever staged, and only the ones chosen.
public enum TeamRepo {
  public enum State: String, Hashable, Sendable {
    case changed, added, deleted, new, conflicted, shared, personal

    public var title: String {
      switch self {
      case .changed: return "Changed here"
      case .added, .new: return "New"
      case .deleted: return "Deleted here"
      case .conflicted: return "Conflict"
      case .shared: return "Shared"
      case .personal: return "Personal"
      }
    }
    /// A local change that can go to the team.
    public var shareable: Bool { [.changed, .added, .deleted, .new].contains(self) }
  }

  public struct File: Identifiable, Hashable, Sendable {
    public let path: String
    public let state: State
    public let labels: [String]
    public var id: String { path }
    public init(path: String, state: State, labels: [String]? = nil) {
      self.path = path
      self.state = state
      self.labels = labels ?? TeamRepo.labels(for: path)
    }
  }

  /// An agent file that changed on the team's branch since the last pull.
  public struct Change: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
      case added = "Added"
      case changed = "Changed"
      case removed = "Removed"
      case renamed = "Renamed"
    }
    public let path: String
    public let kind: Kind
    public let labels: [String]
    public var id: String { path }
    public init(path: String, kind: Kind, labels: [String]? = nil) {
      self.path = path
      self.kind = kind
      self.labels = labels ?? TeamRepo.labels(for: path)
    }
  }

  public struct Status: Sendable {
    public var hasCommit = true
    public let root: URL
    public let branch: String?
    public let upstream: String?
    /// The branch the remote's default points at, such as main.
    public let defaultBranch: String?
    public let remote: String?
    public var pushDestinations: [String] = []
    public let ahead: Int
    public let behind: Int
    public let files: [File]
    public let incoming: [Change]
    /// The repository stores files in Git LFS, which Harnexit doesn't upload.
    public var usesLFS = false
    /// The repository has Git hooks, which Harnexit never runs.
    public var hasHooks = false
    public init(
      root: URL, branch: String?, upstream: String?, defaultBranch: String? = nil,
      remote: String?, ahead: Int = 0, behind: Int = 0, files: [File], incoming: [Change] = []
    ) {
      self.root = root
      self.branch = branch
      self.upstream = upstream
      self.defaultBranch = defaultBranch
      self.remote = remote
      self.ahead = ahead
      self.behind = behind
      self.files = files
      self.incoming = incoming
    }
    public var name: String { root.lastPathComponent }
    /// A branch Harnexit made for a pull request, so not the team's own branch.
    public var onShareBranch: Bool {
      (branch?.hasPrefix("harnexit/") == true || branch?.hasPrefix("harnex/") == true)
        && branch != defaultBranch
    }
    public var shareable: [File] { files.filter(\.state.shareable) }
    /// What this repository relies on that Harnexit leaves to another Git client.
    public var unsupportedNotice: String? {
      switch (usesLFS, hasHooks) {
      case (true, true):
        return
          "This repository uses Git LFS and Git hooks. Harnexit doesn't upload LFS files or run hooks when it commits and pushes. Use your Git client for changes that need them."
      case (true, false):
        return
          "This repository uses Git LFS. Harnexit doesn't upload LFS files, and sharing stops if a chosen file is stored in LFS. Use your Git client for those files."
      case (false, true):
        return
          "This repository has Git hooks, such as pre-commit checks. Harnexit doesn't run them when it commits and pushes. Run them in your Git client before sharing if your team relies on them."
      case (false, false): return nil
      }
    }
    /// Where the remote lives, such as github.com/team/monitoring.
    public var remoteLabel: String? {
      guard let remote else { return nil }
      if remote.hasPrefix("/") || remote.hasPrefix("file://") {
        return "Local Git remote · " + (remote as NSString).lastPathComponent
      }
      return TeamRepo.hostPath(remote).map { $0.host + "/" + $0.path } ?? "Git remote configured"
    }
  }

  // MARK: Which files are agent files

  /// Files only for the person who made them. Harnexit never stages them.
  static let personal = [
    "CLAUDE.local.md", ".claude/settings.local.json", ".claude/agent-memory-local",
  ]
  static let mcpFiles = Array(
    Set(MCPTarget.allCases.map(\.configurationPath) + [".github/mcp.json", "opencode.jsonc"])
  ).sorted()

  /// Every project location Harnexit knows, as literal Git pathspecs.
  static let pathspecs: [String] = {
    var list = ContextSource.all.map(\.path).filter { !$0.contains("*") }
    list += SkillRoot.allCases.map { $0.rawValue + "/skills" }
    list += mcpFiles
    var seen = Set<String>()
    return list.filter { seen.insert($0).inserted }
  }()

  public static func isPersonal(_ path: String) -> Bool {
    personal.contains { path == $0 || path.hasPrefix($0 + "/") }
      || (path.split(separator: "/").last ?? "").contains(".local.")
  }

  public static func readers(_ path: String) -> [String] {
    if path == ".github/mcp.json" { return [MCPTarget.copilot.rawValue] }
    var names = Set(MCPTarget.allCases.filter { $0.configurationPath == path }.map(\.rawValue))
    for source in ContextSource.all where path == source.path || path.hasPrefix(source.path + "/") {
      names.formUnion(source.readers.map(\.rawValue))
    }
    return names.sorted()
  }
  /// What a file is to the agents, such as "Instructions" or "Hooks, Permissions".
  public static func labels(for path: String) -> [String] {
    var labels: [String] = []
    func add(_ label: String) { if !labels.contains(label) { labels.append(label) } }
    if mcpFiles.contains(path) { add("MCP servers") }
    for root in SkillRoot.allCases.map({ $0.rawValue + "/skills" })
    where path.hasPrefix(root + "/") {
      add("Skills")
    }
    for source in ContextSource.all where path == source.path || path.hasPrefix(source.path + "/") {
      add(source.kind.title)
    }
    if path == ".codex/config.toml" { add("MCP servers") }
    return labels.isEmpty ? ["Agent file"] : labels
  }

  // MARK: Reading the repository

  /// Whether the folder is the top of a Git working tree.
  public static func isRepository(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path)
  }

  /// Validate the root without changing Git metadata. Library owns its ignore file.
  @discardableResult
  public static func connect(_ url: URL) throws -> URL {
    let git = Git(root: url)
    let top = try git.topLevel()
    guard top.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path else {
      throw HubError("Open the repository's top folder instead: \(top.path)")
    }
    return top
  }

  public static func status(_ root: URL, cancellation: GitCancellation? = nil) throws -> Status {
    let git = Git(root: root, cancellation: cancellation)
    let branch = git.branch
    let hasCommit = (try? git.text(["rev-parse", "--verify", "HEAD"])) != nil
    let upstream = hasCommit ? git.upstream : nil
    var files: [String: File] = [:]
    let entries = try git.fields(
      ["status", "--porcelain=v2", "-z", "--untracked-files=all", "--"] + pathspecs)
    var index = 0
    while index < entries.count {
      let entry = entries[index]
      index += 1
      var state: State
      var path: String
      switch entry.first {
      case "1":
        let parts = entry.split(separator: " ", maxSplits: 8)
        guard parts.count == 9 else { continue }
        let code = parts[1]
        path = String(parts[8])
        state = code.contains("D") ? .deleted : code.first == "A" ? .added : .changed
      case "2":
        let parts = entry.split(separator: " ", maxSplits: 9)
        guard parts.count == 10 else { continue }
        path = String(parts[9])
        state = .changed
        index += 1  // the original path
      case "u":
        let parts = entry.split(separator: " ", maxSplits: 10)
        guard parts.count == 11 else { continue }
        path = String(parts[10])
        state = .conflicted
      case "?":
        path = String(entry.dropFirst(2))
        state = .new
      default:
        continue
      }
      if isPersonal(path) { state = .personal }
      files[path] = File(path: path, state: state, labels: labels(for: path))
    }
    for path in try git.fields(["ls-files", "-z", "--"] + pathspecs) where files[path] == nil {
      files[path] = File(
        path: path, state: isPersonal(path) ? .personal : .shared, labels: labels(for: path))
    }
    // Personal files are usually ignored, so Git doesn't list them.
    for path in personal where files[path] == nil {
      var folder: ObjCBool = false
      if FileManager.default.fileExists(
        atPath: root.appendingPathComponent(path).path, isDirectory: &folder)
      {
        files[path] = File(path: path, state: .personal, labels: labels(for: path))
      }
    }
    let counts = upstream == nil ? (0, 0) : git.counts
    var result = Status(
      root: root, branch: branch, upstream: upstream, defaultBranch: defaultBranch(git),
      remote: git.remoteURL(),
      ahead: counts.0, behind: counts.1,
      files: files.values.sorted { $0.path < $1.path },
      incoming: upstream == nil ? [] : try incoming(git))
    if result.remote != nil {
      result.pushDestinations = try git.text(["remote", "get-url", "--push", "--all", "origin"])
        .split(separator: "\n").map { address in
          if let parts = hostPath(String(address)) { return parts.host + "/" + parts.path }
          return "Local repository · " + (String(address) as NSString).lastPathComponent
        }
    }
    result.hasCommit = hasCommit
    (result.usesLFS, result.hasHooks) = unsupportedFeatures(root)
    return result
  }

  /// Whether the repository relies on Git LFS or hooks. Only the top folder's
  /// files are read, without following links.
  static func unsupportedFeatures(_ root: URL) -> (lfs: Bool, hooks: Bool) {
    let files = FileManager.default
    func exists(_ path: String) -> Bool {
      (try? files.attributesOfItem(atPath: root.appendingPathComponent(path).path)) != nil
    }
    var lfs = exists(".lfsconfig")
    if !lfs, let attributes = try? Directory(home: root).head(".gitattributes", limit: 262_144) {
      lfs = String(decoding: attributes.data, as: UTF8.self).split(separator: "\n").contains {
        let line = $0.trimmingCharacters(in: .whitespaces)
        return !line.hasPrefix("#") && line.contains("filter=lfs")
      }
    }
    let installed =
      (try? Directory(home: root).child(".git").child("hooks").listing(limit: 1024, partial: true)
        .names) ?? []
    let hooks =
      installed.contains { !$0.hasPrefix(".") && !$0.hasSuffix(".sample") }
      || [".husky", ".pre-commit-config.yaml", "lefthook.yml", "lefthook.yaml", ".lefthook.yml"]
        .contains(where: exists)
    return (lfs, hooks)
  }

  /// The remote's default branch. A clone of an empty repository has no
  /// origin/HEAD, so main or master stand in.
  static func defaultBranch(_ git: Git) -> String? {
    if let head = try? git.text(["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"]),
      head.hasPrefix("origin/")
    {
      return String(head.dropFirst(7))
    }
    return ["main", "master"].first { name in
      (try? git.run(["rev-parse", "--verify", "--quiet", "refs/remotes/origin/" + name])) != nil
    }
  }

  static func incoming(_ git: Git) throws -> [Change] {
    let fields = try git.fields(
      ["diff", "--no-ext-diff", "--no-textconv", "--name-status", "-z", "HEAD...@{u}", "--"]
        + pathspecs)
    var changes: [Change] = []
    var index = 0
    while index + 1 < fields.count {
      let code = fields[index]
      var path = fields[index + 1]
      index += 2
      var kind = Change.Kind.changed
      switch code.first {
      case "A": kind = .added
      case "D": kind = .removed
      case "R", "C":
        // Renames and copies list the old path, then the new one.
        if index < fields.count {
          path = fields[index]
          index += 1
        }
        kind = .renamed
      default: break
      }
      changes.append(Change(path: path, kind: kind, labels: labels(for: path)))
    }
    return changes
  }

  /// What to show for a file. Git makes a patch. Without an earlier version it is the
  /// file's own text, which must never be read as a patch, whatever it starts with.
  public struct FileChange: Sendable, Equatable {
    public let text: String
    public let isPatch: Bool
    public var truncated = false
    public enum Notice: String, Sendable {
      case link = "This change introduces a symbolic link. Its target is not opened."
      case executable = "This change makes the file executable."
      case submodule = "This change introduces a Git submodule."
    }
    public var notice: Notice? = nil

    static let previewLimit = 262_144
    static let gitLimit: UInt64 = 4_194_304

    static func plain(_ data: Data, size: Int, notice: Notice?) -> FileChange {
      let truncated = size > previewLimit
      let text =
        truncated
        ? decodeText(Data(data.prefix(previewLimit))) : String(data: data, encoding: .utf8)
      guard let text, !text.contains("\0") else {
        return FileChange(text: "This file isn't text.", isPatch: false, notice: notice)
      }
      return FileChange(text: text, isPatch: false, truncated: truncated, notice: notice)
    }

    /// Git can emit two patch headers for a type change. Read the NUL-delimited
    /// mode record from the same invocation, independently of all patch content.
    static func fromGit(_ data: Data, path: String, git: Git) throws -> FileChange {
      let parts = data.split(separator: 0, maxSplits: 3, omittingEmptySubsequences: false)
      guard parts.count == 4, parts[1].elementsEqual(path.utf8), parts[2].isEmpty else {
        throw HubError("Cannot verify the file metadata. Refresh Git Sync and review this path.")
      }
      let fields = String(decoding: parts[0], as: UTF8.self).split(separator: " ")
      guard fields.count == 5, fields[0].first == ":" else {
        throw HubError("Cannot verify Git file permissions.")
      }
      let old = fields[0].dropFirst()
      let new = fields[1]
      let notice: Notice?
      switch new {
      case "120000": notice = .link
      case "100755" where old != new: notice = .executable
      case "160000": notice = .submodule
      default: notice = nil
      }
      if old == "000000", new != "160000" {
        // New incoming files have no previous text. Read the exact blob, even
        // if the upstream ref moves between the diff and the preview.
        let oid = fields[3]
        guard [40, 64].contains(oid.count), oid.allSatisfy({ $0.isHexDigit }) else {
          throw HubError("Cannot verify the incoming file.")
        }
        let bytes = try git.run(["cat-file", "blob", String(oid)], outputLimit: gitLimit)
        return plain(bytes, size: bytes.count, notice: notice)
      }
      return FileChange(
        text: String(decoding: parts[3], as: UTF8.self), isPatch: true, notice: notice)
    }
  }

  private static func parent(_ root: URL, path: String) throws -> (Directory, String) {
    var parts = try ContextShare.checked(path).split(separator: "/").map(String.init)
    let name = parts.removeLast()
    var folder = try Directory(home: root)
    for part in parts { folder = try folder.child(part) }
    return (folder, name)
  }

  public static func isRegularFile(_ root: URL, path: String) -> Bool {
    guard let (folder, name) = try? parent(root, path: path),
      let info = try? folder.info(name)
    else { return false }
    return info.st_mode & S_IFMT == S_IFREG
  }

  public static func diff(_ root: URL, path: String, incoming: Bool) throws -> FileChange {
    if path.hasSuffix("/") {
      return FileChange(text: "This folder is a separate Git repository.", isPatch: false)
    }
    _ = try ContextShare.checked(path)
    let git = Git(root: root)
    let options = [
      "diff", "--no-color", "--no-ext-diff", "--no-textconv",
      "--no-renames", "--raw", "-z", "--no-abbrev", "--patch",
    ]
    let committed =
      !incoming
      && (try? git.run(["rev-parse", "--verify", "--quiet", "HEAD:" + path])) != nil
    if incoming || committed {
      let data = try git.run(
        options + [incoming ? "HEAD...@{u}" : "HEAD", "--", path], outputLimit: FileChange.gitLimit)
      if !data.isEmpty { return try FileChange.fromGit(data, path: path, git: git) }
      if incoming {
        throw HubError("The incoming change is no longer available. Refresh Git Sync.")
      }
    }
    let (folder, name) = try parent(root, path: path)
    guard let info = try folder.info(name) else { throw HubError("File no longer exists.") }
    // A committed file that reaches this point is unchanged, so there is no change to flag.
    if info.st_mode & S_IFMT == S_IFLNK {
      return FileChange(
        text: "Symbolic link", isPatch: false, notice: committed ? nil : .link)
    }
    guard info.st_mode & S_IFMT == S_IFREG else { throw HubError("Not a regular file.") }
    let notice: FileChange.Notice? =
      !committed && info.st_mode & 0o111 != 0 ? .executable : nil
    let file = try folder.head(name, limit: FileChange.previewLimit)
    return FileChange.plain(file.data, size: file.size, notice: notice)
  }

  // MARK: Changing the repository

  public static func fetch(_ root: URL, cancellation: GitCancellation? = nil) throws {
    let git = Git(root: root, cancellation: cancellation)
    let remote = git.remoteURL()
    if cancellation?.isCancelled == true { throw CancellationError() }
    guard remote != nil else { return }
    try git.run(["fetch", "--prune"], timeout: 25)
  }

  /// Brings the branch up to date only when that needs no merge. Only the
  /// download can be cancelled: the local fast-forward that follows is quick,
  /// and stopping it could leave the index half written.
  public static func pull(_ root: URL, cancellation: GitCancellation? = nil) throws {
    try Git(root: root, cancellation: cancellation).run(["fetch", "--prune"], timeout: 120)
    if cancellation?.isCancelled == true { throw CancellationError() }
    do {
      try Git(root: root).run(["merge", "--ff-only", "--no-edit", "@{u}"], timeout: 120)
    } catch let failure as Git.Failure {
      let output = failure.output
      if output.contains("would be overwritten") {
        let files = output.split(separator: "\n").filter { $0.hasPrefix("\t") }
          .map { $0.trimmingCharacters(in: .whitespaces) }
        throw HubError(
          "Pulling would overwrite your edits"
            + (files.isEmpty ? "" : " to " + files.joined(separator: ", "))
            + ". Share them with the team or undo them first. Nothing was changed.")
      }
      if output.contains("Not possible to fast-forward") || output.contains("diverge") {
        throw HubError(
          "This branch and the team's both have new commits, so they need a merge. Harnexit doesn't merge. Merge in Terminal or your Git app, then refresh."
        )
      }
      throw failure
    }
  }

  /// Switches to another existing branch, such as main after a pull request.
  /// Git refuses, and changes nothing, if local edits would be lost.
  public static func switchBranch(_ root: URL, to branch: String) throws {
    let git = Git(root: root)
    try git.run(["check-ref-format", "--branch", branch])
    try git.run(["switch", "--no-guess", branch])
  }

  /// Pushes the current branch and makes it track the remote branch. The
  /// remote updates its branch in one step, so a cancelled push either
  /// happened completely or not at all.
  public static func push(_ root: URL, cancellation: GitCancellation? = nil) throws {
    let git = Git(root: root)
    guard let branch = git.branch else { throw HubError("Switch to a branch before pushing.") }
    let head = try git.text(["rev-parse", "--verify", "HEAD"])
    let pushURLs = try git.text(["remote", "get-url", "--push", "--all", "origin"])
    let sameRemote = pushURLs == git.remoteURL()
    try ShareSafety.outgoing(git, head: head, excludeOrigin: sameRemote)
    try Git(root: root, cancellation: cancellation).run(
      ["push", "--no-follow-tags", "origin", head + ":refs/heads/" + branch], timeout: 180)
    // Once the push is through, record the upstream even if Cancel came late.
    try git.run(["branch", "--set-upstream-to=origin/" + branch, branch])
  }

  /// Commits the chosen agent files on a new branch, pushes it, and returns
  /// the page where the pull request can be opened.
  /// Committing can't be cancelled; the push that follows can.
  public static func share(
    _ root: URL, paths: [String], message: String, branch: String,
    cancellation: GitCancellation? = nil
  ) throws -> URL? {
    let git = Git(root: root)
    let current = try status(root)
    guard current.hasCommit else { throw HubError("Create the first commit before sharing.") }
    let allowed = Set(current.shareable.map(\.path))
    guard !paths.isEmpty else { throw HubError("Choose at least one file to share.") }
    for path in paths where !allowed.contains(path) {
      throw HubError("\(path) isn't a changed agent file, so Harnexit won't commit it.")
    }
    // Adding a partially staged file would replace the user's index version.
    // Read the index once, without passing the selected paths as arguments.
    let staged = Set(
      try git.fields([
        "diff", "--cached", "--no-ext-diff", "--no-renames", "--name-only", "-z", "--",
      ]))
    if let path = paths.first(where: staged.contains) {
      throw HubError(
        "You already staged changes to \(path). Commit or unstage them before sharing this file.")
    }
    let summary = message.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !summary.isEmpty else { throw HubError("Write a short message for the team.") }
    try git.run(["check-ref-format", "--branch", branch])
    try ShareSafety.files(root, paths: paths)
    try ShareSafety.check(summary, location: "commit message")
    try ShareSafety.check(branch, location: "branch name")
    try git.run(["switch", "-c", branch])
    // The paths go through standard input: as arguments, a few thousand files would
    // pass the 4,096 arguments a process can be started with.
    let list = Data(paths.joined(separator: "\0").utf8)
    let fromInput = ["--pathspec-from-file=-", "--pathspec-file-nul"]
    do {
      try git.run(["add"] + fromInput, input: list)
      try git.run(["commit", "--only", "-m", summary] + fromInput, timeout: 120, input: list)
    } catch {
      // Leave the files as they were and return to the previous branch.
      _ = try? git.run(["reset", "-q"] + fromInput, input: list)
      _ = try? git.run(["switch", "-"])
      _ = try? git.run(["branch", "-D", branch])
      throw error
    }
    do { try push(root, cancellation: cancellation) } catch {
      if cancellation?.isCancelled == true {
        throw HubError(
          "Committed on \(branch), but the push was cancelled. Check the remote before retrying."
        )
      }
      throw HubError(
        "Committed on \(branch), but the push failed. "
          + (error.localizedDescription) + " Fix access, then choose Push in Harnexit Git Sync.")
    }
    return git.remoteURL().flatMap { pullRequestURL(remote: $0, branch: branch) }
  }

  public static func suggestedBranch(_ date: Date = Date()) -> String {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyyyMMdd-HHmm"
    return "harnexit/agent-context-" + format.string(from: date)
  }

  /// Things a reviewer should know before the team gets these files.
  public static func warnings(_ root: URL, paths: [String]) -> [String] {
    let git = Git(root: root)
    let permissions = [
      "permissions", "permission", "autoRun", "approval_policy", "sandbox_mode",
      "default_permissions", "approvals_reviewer", "sandbox_workspace_write",
    ]
    var notes: [String] = []
    do { try ShareSafety.files(root, paths: paths) } catch {
      notes.append(error.localizedDescription)
    }
    for path in paths {
      let name = String(path.split(separator: "/").last ?? "")
      if path.contains("/scripts/") || name.hasSuffix(".sh") {
        notes.append("\(path): a script that agents can run on teammates' machines.")
      }
      let toml = name.hasSuffix(".toml")
      let settings = name.hasSuffix(".json") || name.hasSuffix(".jsonc") || toml
      guard settings else { continue }
      let after = try? ContextShare.read(home: root, path: path)
      let before = git.show("HEAD", path)
      func changed(_ keys: [String]) -> Bool {
        settingsSection(before ?? "{}", toml: toml, keys: keys)
          != settingsSection(after ?? "{}", toml: toml, keys: keys)
      }
      if name == "hooks.json" ? before != after : settings && changed(["hooks"]) {
        notes.append("\(path): hooks run commands on every teammate's machine. Check each command.")
      }
      if name == "sandbox.json" || name == "permissions.json"
        ? before != after : settings && changed(permissions)
      {
        notes.append(
          "\(path): permissions change what every teammate's agents may do without asking.")
      }
      if settings && changed(["mcpServers", "mcp_servers", "mcp"]) {
        notes.append("\(path): every teammate's agents will connect to these MCP servers.")
      }
    }
    return notes
  }

  // MARK: Pull requests

  static func hostPath(_ remote: String) -> (host: String, path: String)? {
    var host: String
    var path: String
    if let url = URL(string: remote), let scheme = url.scheme,
      ["https", "http", "ssh"].contains(scheme),
      let name = url.host
    {
      host = name
      path = url.path
    } else if let at = remote.firstIndex(of: "@"), let colon = remote[at...].firstIndex(of: ":") {
      host = String(remote[remote.index(after: at)..<colon])
      path = String(remote[remote.index(after: colon)...])
    } else {
      return nil
    }
    path = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    if path.hasSuffix(".git") { path.removeLast(4) }
    host = host.lowercased()
    return path.isEmpty ? nil : (host, path)
  }

  /// The page that opens a pull request for a pushed branch, for GitHub,
  /// GitLab and Bitbucket remotes.
  public static func pullRequestURL(remote: String, branch: String) -> URL? {
    guard let (host, path) = hostPath(remote) else { return nil }
    var query = CharacterSet.urlQueryAllowed
    query.remove(charactersIn: "&=+/?")
    let encoded = branch.addingPercentEncoding(withAllowedCharacters: query) ?? branch
    if host.contains("github") {
      // GitHub's own push message links to the branch with its slashes.
      let name = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch
      return URL(string: "https://\(host)/\(path)/pull/new/\(name)")
    }
    if host.contains("gitlab") {
      return URL(
        string:
          "https://\(host)/\(path)/-/merge_requests/new?merge_request%5Bsource_branch%5D=\(encoded)"
      )
    }
    if host.contains("bitbucket") {
      return URL(string: "https://\(host)/\(path)/pull-requests/new?source=\(encoded)")
    }
    return nil
  }

  // MARK: Cloning

  /// Accepts https://, ssh:// and git@host:owner/repo addresses only.
  @discardableResult
  public static func validateCloneURL(_ raw: String) throws -> String {
    let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let usage = "Use an https://, ssh:// or git@host:owner/repo address."
    guard !url.isEmpty, !url.hasPrefix("-"), !url.contains("::"),
      !url.contains(where: { $0.isWhitespace || $0.isNewline })
    else { throw HubError(usage) }
    if url.hasPrefix("https://") || url.hasPrefix("ssh://") {
      guard let parsed = URL(string: url), parsed.host?.isEmpty == false, parsed.path.count > 1
      else { throw HubError(usage) }
      guard parsed.password == nil, parsed.query == nil, parsed.fragment == nil,
        parsed.scheme != "https" || parsed.user == nil
      else {
        throw HubError(
          "Remove the password or token from the address. Harnexit signs in with your Git setup.")
      }
      return url
    }
    guard url.wholeMatch(of: #/[A-Za-z0-9._-]+@[A-Za-z0-9.-]+:[A-Za-z0-9._~\/-]+/#) != nil else {
      throw HubError(usage)
    }
    return url
  }

  public static func repositoryName(_ url: String) -> String? {
    var name =
      url.trimmingCharacters(in: CharacterSet(charactersIn: "/ \n"))
      .split(whereSeparator: { $0 == "/" || $0 == ":" }).last.map(String.init) ?? ""
    if name.hasSuffix(".git") { name.removeLast(4) }
    guard !name.isEmpty, name != ".", name != "..", !name.hasPrefix("-"),
      name.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) })
    else { return nil }
    return name
  }

  /// ~/Developer, or ~/Projects when only that exists.
  public static func suggestedParent(home: URL) -> URL {
    for name in ["Developer", "Projects"] {
      var folder: ObjCBool = false
      let url = home.appendingPathComponent(name)
      if FileManager.default.fileExists(atPath: url.path, isDirectory: &folder), folder.boolValue {
        return url
      }
    }
    return home.appendingPathComponent("Developer")
  }

  /// Where a clone goes: a folder named after the repository. The home
  /// folder itself is never used; its clones go into ~/Developer.
  public static func cloneDestination(url: String, parent: URL, home: URL) throws -> URL {
    try validateCloneURL(url)
    guard let name = repositoryName(url) else {
      throw HubError("Harnexit can't tell the repository's name from this address.")
    }
    var folder = parent.standardizedFileURL
    if folder.path == home.standardizedFileURL.path {
      folder = home.appendingPathComponent("Developer")
    }
    let destination = folder.appendingPathComponent(name)
    if let contents = try? FileManager.default.contentsOfDirectory(atPath: destination.path),
      !contents.isEmpty
    {
      throw HubError(
        "\(destination.path) already exists. Open it as a clone, or choose another folder.")
    }
    if FileManager.default.fileExists(atPath: destination.path),
      (try? FileManager.default.contentsOfDirectory(atPath: destination.path)) == nil
    {
      throw HubError("\(destination.path) already exists and isn't a folder.")
    }
    return destination
  }

  /// Clones an https:// or SSH address into `destination`, which Git
  /// requires to be missing or empty.
  public static func clone(
    _ url: String, to destination: URL, cancellation: GitCancellation? = nil
  ) throws {
    try clone(
      try validateCloneURL(url), to: destination, protocols: "https:ssh",
      cancellation: cancellation)
  }

  /// `protocols` limits how Git may connect, including for submodules.
  /// A folder this clone created is removed again if the clone stops early.
  static func clone(
    _ url: String, to destination: URL, protocols: String, cancellation: GitCancellation? = nil
  ) throws {
    let parent = destination.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    // Never remove a destination created by another process during a transfer.
    let existing = try Directory(home: parent).info(destination.lastPathComponent)
    if let existing, existing.st_mode & S_IFMT != S_IFDIR {
      throw HubError("Choose an empty folder.")
    }
    let stage = parent.appendingPathComponent(".harnexit-clone-" + UUID().uuidString)
    let target = existing == nil ? stage.appendingPathComponent("checkout") : destination
    if existing == nil {
      try FileManager.default.createDirectory(
        at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }
    defer { if existing == nil { try? FileManager.default.removeItem(at: stage) } }
    do {
      try Git(root: parent, cancellation: cancellation).run(
        ["clone", "--", url, target.path], timeout: 250,
        environment: ["GIT_ALLOW_PROTOCOL": protocols])
      if existing == nil {
        guard renamex_np(target.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
          throw HubError(
            "Could not move the clone into place. Check the destination and choose an unused name.")
        }
      }
    } catch {
      guard let failure = error as? Git.Failure else { throw error }
      let text = failure.output.lowercased()
      if text.contains("authentication") || text.contains("could not read username")
        || text.contains("permission denied") || text.contains("terminal prompts disabled")
      {
        throw HubError(
          "Git couldn't sign in to this repository. Sign in once in Terminal with gh auth login, or add an SSH key to your Git host, then try again."
        )
      }
      throw failure
    }
  }
}
