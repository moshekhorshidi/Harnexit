import Darwin
import Foundation
import SkillInventory

public final class GitCancellation: @unchecked Sendable {
  private let lock = NSLock()
  private var cancelled = false
  public init() {}
  public func cancel() { lock.withLock { cancelled = true } }
  public var isCancelled: Bool { lock.withLock { cancelled } }
}

/// Runs the system `git` for one folder. Arguments go straight to the process,
/// never through a shell. Git never asks for anything here: it signs in with
/// the user's SSH agent or credential helper, or fails with its own message.
public struct Git: Sendable {
  public let root: URL
  private let cancellation: GitCancellation?
  public init(root: URL, cancellation: GitCancellation? = nil) {
    self.root = root
    self.cancellation = cancellation
  }

  static let executable = URL(fileURLWithPath: "/usr/bin/git")

  public struct Failure: LocalizedError {
    public let command: String
    public let output: String
    public var errorDescription: String? {
      if output.contains("active developer path") || output.contains("xcrun: error") {
        return
          "Harnexit needs Git. Install Apple's Command Line Tools with xcode-select --install, then try again."
      }
      let lines = output.split(separator: "\n").map {
        $0.trimmingCharacters(in: .whitespaces)
      }.filter { !$0.isEmpty && !$0.hasPrefix("hint:") }
      let text = lines.suffix(6).joined(separator: " ")
      return "git " + command + " failed" + (text.isEmpty ? "." : ": " + text)
    }
  }

  // Anonymous files let Git write both streams without depending on other worker threads.
  private static func scratch() throws -> FileHandle {
    var path = Array(
      (FileManager.default.temporaryDirectory.appendingPathComponent("harnexit-git.XXXXXX").path)
        .utf8CString)
    let fd = mkstemp(&path)
    guard fd >= 0 else { throw HubError("Cannot allocate temporary Git output.") }
    guard unlink(path) == 0 else {
      close(fd)
      throw HubError("Cannot secure temporary Git output.")
    }
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
  }

  /// Runs `git -C root <arguments>` and returns standard output.
  @discardableResult
  public func run(
    _ arguments: [String], timeout: TimeInterval = 60, environment extra: [String: String] = [:],
    input: Data? = nil, outputLimit: UInt64? = nil
  ) throws -> Data {
    if TeamRepo.isRepository(root) {
      try checkConfiguration()
    }
    return try execute(
      arguments, timeout: timeout, environment: extra, input: input, outputLimit: outputLimit)
  }

  // Inspect the repository configuration before every operation, including background refresh.
  // No includes, no pager, no execution of repository hooks or file monitors.
  private func checkConfiguration() throws {
    let data = try execute(
      ["config", "--show-scope", "--no-includes", "--null", "--list"], timeout: 10, environment: [:]
    )
    var fields = data.split(separator: 0).makeIterator()
    while let scope = fields.next() {
      guard let entry = fields.next() else { throw HubError("Cannot inspect Git configuration.") }
      let source = String(decoding: scope, as: UTF8.self)
      guard source == "local" || source == "worktree" else { continue }
      let parts = entry.split(separator: 10, maxSplits: 1, omittingEmptySubsequences: false)
      let key = String(decoding: parts[0], as: UTF8.self).lowercased()
      let value = parts.count > 1 ? String(decoding: parts[1], as: UTF8.self) : ""
      if Self.unsafe(key, value) {
        // Subsections can contain an entire URL, including credentials.
        let names = key.split(separator: ".")
        let label = names.count > 2 ? String(names.first!) + ".*." + String(names.last!) : key
        throw HubError(
          "Git Sync stopped because of the " + source + " setting " + label
            + ". Review it in a trusted Git client.")
      }
    }
  }

  static func unsafe(_ key: String, _ value: String) -> Bool {
    if key == "core.fsmonitor" { return !["false", "off", "no", "0"].contains(value.lowercased()) }
    let blocked = [
      "core.sshcommand", "core.gitproxy", "core.askpass", "core.editor",
      "core.pager", "core.alternaterefscommand", "core.worktree", "sequence.editor",
      "interactive.difffilter", "diff.external", "gpg.program", "gpg.ssh.defaultkeycommand",
      "ssh.variant", "credential.helper", "core.attributesfile", "core.excludesfile",
      "push.pushoption",
    ]
    if blocked.contains(key)
      || [
        "include.", "includeif.", "credential.", "url.", "alias.", "pager.", "protocol.",
        "difftool.", "mergetool.", "hook.", "lfs.customtransfer.", "lfs.extension.",
      ].contains(where: key.hasPrefix)
    {
      return true
    }
    let suffix = String(key.split(separator: ".").last ?? "")
    switch key.split(separator: ".").first {
    case "filter": return ["process", "clean", "smudge"].contains(suffix)
    case "remote":
      if suffix == "url" || suffix == "pushurl" {
        if value.hasPrefix("/") || value.hasPrefix("file://") { return false }
        return (try? TeamRepo.validateCloneURL(value)) == nil
      }
      return ["uploadpack", "receivepack", "vcs", "proxy", "proxyauthmethod", "mirror"].contains(
        suffix)
    case "diff": return ["command", "textconv"].contains(suffix)
    case "merge": return ["driver", "tool"].contains(suffix)
    case "gpg": return suffix == "program" || suffix == "defaultkeycommand"
    case "http":
      return !["version", "postbuffer", "lowspeedlimit", "lowspeedtime"].contains(suffix)
    case "submodule": return suffix == "update" && value.hasPrefix("!")
    case "tar": return suffix == "command"
    case "trailer": return suffix == "command" || suffix == "cmd"
    // Git LFS starts this program for uploads and downloads.
    case "lfs": return suffix == "standalonetransferagent"
    default: return false
    }
  }

  private func execute(
    _ arguments: [String], timeout: TimeInterval, environment extra: [String: String],
    input: Data? = nil, outputLimit: UInt64? = nil
  ) throws -> Data {
    if cancellation?.isCancelled == true { throw CancellationError() }
    let process = Process()
    process.executableURL = Self.executable
    // Literal pathspecs: a file name is never read as a pattern.
    process.arguments =
      [
        "-C", root.path, "--no-pager", "--no-replace-objects", "--literal-pathspecs", "-c",
        "core.fsmonitor=false", "-c",
        "core.hooksPath=/dev/null", "-c", "protocol.ext.allow=never", "-c", "protocol.allow=never",
        "-c", "protocol.https.allow=always", "-c", "protocol.ssh.allow=always", "-c",
        "protocol.file.allow=user", "-c", "submodule.recurse=false", "-c",
        "fetch.recurseSubmodules=false", "-c", "push.recurseSubmodules=no", "-c",
        "maintenance.auto=false",
        "-c", "gc.auto=0",
      ] + arguments
    // Past 4,096 arguments, starting a process raises an Objective-C exception that
    // Swift can't catch and the app would quit. Long path lists go through input.
    guard (process.arguments?.count ?? 0) < 4_096 else {
      throw Failure(
        command: arguments.first ?? "", output: "too many arguments for one Git command.")
    }
    var environment = ProcessInfo.processInfo.environment
    for key in environment.keys
    where key.hasPrefix("GIT_")
      && ![
        "GIT_CONFIG_GLOBAL", "GIT_CONFIG_NOSYSTEM", "GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL",
        "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL",
      ].contains(key)
    { environment.removeValue(forKey: key) }
    environment["GIT_TERMINAL_PROMPT"] = "0"
    environment["GCM_INTERACTIVE"] = "never"
    environment["GIT_OPTIONAL_LOCKS"] = "0"
    environment.merge(extra) { $1 }
    process.environment = environment
    let stdin = try input.map { data in
      let file = try Self.scratch()
      try file.write(contentsOf: data)
      try file.seek(toOffset: 0)
      return file
    }
    // Close every file here: deallocation would close them only once the Process goes.
    defer { try? stdin?.close() }
    process.standardInput = stdin ?? FileHandle.nullDevice
    let output = try Self.scratch()
    defer { try? output.close() }
    let errors = try Self.scratch()
    defer { try? errors.close() }
    process.standardOutput = output
    process.standardError = errors
    // Without a termination handler, Foundation keeps every finished Process in memory.
    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    do { try process.run() } catch {
      throw Failure(command: arguments.first ?? "", output: error.localizedDescription)
    }
    let deadline = DispatchTime.now() + timeout
    while exited.wait(
      timeout: cancellation == nil ? deadline : min(deadline, .now() + .milliseconds(50)))
      == .timedOut
    {
      guard cancellation?.isCancelled == true || DispatchTime.now() >= deadline else { continue }
      let pid = process.processIdentifier
      // Signal helpers only if Git owns a separate process group.
      if pid > 1 && process.isRunning {
        let target = getpgid(pid) == pid ? -pid : pid
        kill(target, SIGTERM)
        if exited.wait(timeout: .now() + 0.5) == .timedOut && process.isRunning {
          kill(target, SIGKILL)
          _ = exited.wait(timeout: .now() + 1)
        }
      }
      if cancellation?.isCancelled == true { throw CancellationError() }
      throw Failure(
        command: arguments.first ?? "", output: "timed out after \(Int(timeout)) seconds.")
    }
    if process.terminationStatus != 0 {
      try errors.seek(toOffset: 0)
      throw Failure(
        command: arguments.first ?? "",
        output: String(decoding: try errors.read(upToCount: 65536) ?? Data(), as: UTF8.self))
    }
    if let outputLimit, try output.seekToEnd() > outputLimit {
      throw HubError(
        "Git output exceeds the review limit. Inspect the complete change in Git before continuing."
      )
    }
    try output.seek(toOffset: 0)
    return try output.readToEnd() ?? Data()
  }

  func text(_ arguments: [String], timeout: TimeInterval = 60) throws -> String {
    String(decoding: try run(arguments, timeout: timeout), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// NUL-separated output, as from `-z`.
  func fields(_ arguments: [String]) throws -> [String] {
    try run(arguments).split(separator: 0, omittingEmptySubsequences: true).map {
      String(decoding: $0, as: UTF8.self)
    }
  }

  // MARK: Repository facts

  public func topLevel() throws -> URL {
    URL(fileURLWithPath: try text(["rev-parse", "--show-toplevel"]))
  }
  public var branch: String? { try? text(["symbolic-ref", "--quiet", "--short", "HEAD"]) }
  public var upstream: String? {
    try? text(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"])
  }
  public func remoteURL(_ name: String = "origin") -> String? {
    try? text(["remote", "get-url", name])
  }
  /// Commits on this branch that the upstream lacks, and the other way round.
  public var counts: (ahead: Int, behind: Int) {
    guard let line = try? text(["rev-list", "--left-right", "--count", "HEAD...@{u}"]) else {
      return (0, 0)
    }
    let numbers = line.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
    return numbers.count == 2 ? (numbers[0], numbers[1]) : (0, 0)
  }
  /// A file as it is at a revision, or nil if it isn't there.
  public func show(_ revision: String, _ path: String) -> String? {
    guard let data = try? run(["show", revision + ":" + path]) else { return nil }
    return String(data: data, encoding: .utf8)
  }
}
