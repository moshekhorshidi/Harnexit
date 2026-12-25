import Darwin
import Foundation
import HarnexitKit
import Testing

@testable import HarnexitKit

/// Git Sync with large repositories, many changes, parallel use and a network
/// that refuses or never answers. Workspaces named `<size>-git` hold a commit,
/// changed and new agent files, and updates waiting on a local bare origin.
@Suite(.serialized, .enabled(if: Perf.enabled)) struct GitBenchmarks {
  @Test(.timeLimit(.minutes(30))) func statusFetchAndScan() throws {
    let start = Date()
    for profile in Perf.profiles(git: true) {
      guard let git = profile.manifest.git else { continue }
      var status: TeamRepo.Status?
      let read = try sample(iterations: 5) { status = try TeamRepo.status(profile.root) }
      let shareable = status?.shareable.map(\.path) ?? []
      Report.record(
        "Read Git state", area: "Git", profile: profile.name, stats: read,
        note: "\(git.tracked) tracked files; \(shareable.count) changed or new agent files, "
          + "\(status?.incoming.count ?? 0) incoming")
      Report.record(
        "Changed agent files found", area: "Capacity", profile: profile.name, unit: "%",
        value: Double(shareable.count) / Double(max(1, git.changed + git.untracked)) * 100,
        goal: .atLeast(100, .value),
        note: "\(shareable.count) of \(git.changed + git.untracked) changed and new files")
      Report.record(
        "Team updates found", area: "Capacity", profile: profile.name, unit: "%",
        value: Double(status?.incoming.count ?? 0) / Double(max(1, git.incoming)) * 100,
        goal: .atLeast(100, .value),
        note: "\(status?.incoming.count ?? 0) of \(git.incoming) files changed on origin")

      let fetch = try sample(iterations: 3) { try TeamRepo.fetch(profile.root) }
      Report.record(
        "Fetch team updates", area: "Git", profile: profile.name, stats: fetch,
        note: "From a local origin, so this is Git's own work without network time")

      let scan = try sample(iterations: 3) { try ShareSafety.files(profile.root, paths: shareable) }
      Report.record(
        "Secret scan of changed files", area: "Git", profile: profile.name, stats: scan,
        note: "\(shareable.count) files")
      // The review starts Git once per file, so thousands of files take minutes.
      let heavy = shareable.count > 1_000
      let review = sample(iterations: heavy ? 1 : 3, warmup: heavy ? 0 : 1) {
        _ = TeamRepo.warnings(profile.root, paths: shareable)
      }
      Report.record(
        "Share review warnings", area: "Git", profile: profile.name, stats: review,
        note: "Hook and permission changes in \(shareable.count) files")

      // The review reads each file's committed version, so Git must still work after it.
      let working = (try? TeamRepo.status(profile.root)) != nil
      Report.record(
        "Git works after the share review", area: "Git", profile: profile.name, unit: "count",
        value: working ? 1 : 0, goal: .atLeast(1, .value),
        note: "\(Resources.openFiles()) files open in this process afterwards")
      if !working { break }
    }
    let left = Resources.gitProcesses(since: start)
    Report.record(
      "Git processes left running", area: "Git", unit: "count", value: Double(left.count),
      goal: .atMost(0, .value), note: left.joined(separator: ", "))
    #expect(left.isEmpty)
  }

  /// Every Git command must give back its files and its Process. A share review
  /// starts Git once per file, and an app opened from Finder may have only 256
  /// files open at once.
  @Test func gitGivesBackFilesAndMemory() throws {
    guard let profile = Perf.profiles(git: true).first else { return }
    let git = Git(root: profile.root)
    let path = try git.text(["ls-files", "--", "AGENTS.md"])
    for _ in 0..<20 { autoreleasepool { _ = git.show("HEAD", path) } }
    let files = Resources.openFiles()
    let memory = Resources.footprint()
    let start = Date()
    var failed = 0
    // In a repository each read starts two Git processes: a configuration check, then the command.
    for _ in 0..<1_000 {
      autoreleasepool { if git.show("HEAD", path) == nil { failed += 1 } }
    }
    let each = Date().timeIntervalSince(start) * 1000 / 1_000
    let added = Resources.openFiles() - files
    let growth = Resources.footprint() - memory
    Report.record(
      "Open files left by 1,000 Git reads", area: "Git", profile: profile.name, unit: "count",
      value: Double(added), goal: .atMost(0, .value),
      note: String(format: "2,000 Git processes, %.1f ms per read; %d failed", each, failed))
    Report.record(
      "Memory growth over 1,000 Git reads", area: "Memory", profile: profile.name, unit: "MB",
      value: growth, goal: .atMost(10, .value),
      note: "A finished Process that isn't released keeps about 15 KB")
    #expect(added <= 0)
    #expect(failed == 0)
  }

  /// Shares every changed agent file in one commit and pushes it, on a copy of
  /// the workspace and its origin.
  @Test(.timeLimit(.minutes(30))) func shareEveryChange() throws {
    for profile in Perf.profiles(git: true) {
      guard let git = profile.manifest.git else { continue }
      let copy = try Perf.copy(profile)
      defer { Perf.discard(copy) }
      let origin = copy.deletingLastPathComponent().appendingPathComponent("origin.git")
      try FileManager.default.copyItem(at: URL(fileURLWithPath: git.origin), to: origin)
      try Git(root: copy).run(["remote", "set-url", "origin", origin.path])
      let paths = try TeamRepo.status(copy).shareable.map(\.path)
      let branch = "harnexit/perf-\(paths.count)"
      var problem: String?
      let ms = timed {
        do {
          _ = try TeamRepo.share(copy, paths: paths, message: "Update agent files", branch: branch)
        } catch { problem = error.localizedDescription }
      }.1
      let pushed =
        (try? Git(root: origin).run(["rev-parse", "--verify", "refs/heads/" + branch]))
        != nil
      Report.record(
        "Share changes with the team", area: "Git", profile: profile.name, value: ms,
        goal: problem == nil && pushed ? .info : .gap,
        note: "\(paths.count) files: branch, commit, outgoing secret scan and push"
          + (problem.map { "; failed: " + $0.prefix(160) } ?? ""))
      #expect(problem == nil)
      #expect(pushed)
    }
  }

  /// Many Git reads at once, from GCD threads and from Swift tasks, must all
  /// finish. A hang here fails the time limit.
  @Test(.timeLimit(.minutes(10))) func parallelReads() async throws {
    // Large outputs once filled pipe buffers and hung, so prefer the 10,000-file repository.
    let profiles = Perf.profiles(git: true)
    guard let profile = profiles.last(where: { $0.size != "very-large" }) ?? profiles.first
    else { return }
    let start = Date()
    let failures = Counter()
    let threads = timed {
      DispatchQueue.concurrentPerform(iterations: 48) { _ in
        if (try? TeamRepo.status(profile.root)) == nil { failures.add() }
      }
    }.1
    let tasks = await timedAsync {
      await withTaskGroup(of: Bool.self) { group in
        for _ in 0..<32 {
          group.addTask { (try? TeamRepo.status(profile.root)) != nil }
        }
        for await ok in group where !ok { failures.add() }
      }
    }.1
    Report.record(
      "48 parallel Git reads on GCD threads", area: "Git", profile: profile.name, value: threads,
      note: "\(failures.value) failed")
    Report.record(
      "32 parallel Git reads in Swift tasks", area: "Git", profile: profile.name, value: tasks)
    Report.record(
      "Parallel Git reads that failed", area: "Git", profile: profile.name, unit: "count",
      value: Double(failures.value), goal: .atMost(0, .value))
    let left = Resources.gitProcesses(since: start)
    #expect(failures.value == 0)
    #expect(left.isEmpty, "Left running: \(left)")
  }

  @Test func cancelStalledFetch() async throws {
    let server = try SilentServer()
    defer { server.stop() }
    let repo = try Self.smallRepository(remote: "https://127.0.0.1:\(server.port)/team/agents.git")
    defer { try? FileManager.default.removeItem(at: repo.deletingLastPathComponent()) }
    let token = GitCancellation()
    let start = Date()
    let task = Task.detached { try TeamRepo.fetch(repo, cancellation: token) }
    try await Task.sleep(for: .milliseconds(500))
    let before = Date()
    token.cancel()
    do {
      try await task.value
      Issue.record("Expected cancellation")
    } catch is CancellationError {}
    let latency = -before.timeIntervalSinceNow * 1000
    Report.record("Cancel stalled fetch", area: "Git", value: latency, goal: .atMost(2000, .value))
    #expect(latency < 2000)
    try await Task.sleep(for: .milliseconds(500))
    #expect(Resources.gitProcesses(since: start).isEmpty)
    _ = try TeamRepo.status(repo)
  }

  /// Measure the network deadline independently of cancellation.
  @Test(
    .enabled(if: Perf.environment["HARNEXIT_PERF_NETWORK"] == "1"), .timeLimit(.minutes(5)))
  func stalledNetwork() throws {
    let server = try SilentServer()
    defer { server.stop() }
    let repo = try Self.smallRepository(remote: "https://127.0.0.1:\(server.port)/team/agents.git")
    defer { try? FileManager.default.removeItem(at: repo.deletingLastPathComponent()) }
    let start = Date()
    var message = ""
    let ms = timed {
      do { try TeamRepo.fetch(repo) } catch { message = error.localizedDescription }
    }.1
    usleep(500_000)
    let left = Resources.gitProcesses(since: start)
    Report.record(
      "Fetch from a server that never answers", area: "Git", value: ms,
      goal: .atMost(30_000, .value),
      note: (message.isEmpty ? "no error reported" : String(message.prefix(120)))
        + "")
    Report.record(
      "Git processes left after a stalled fetch", area: "Git", unit: "count",
      value: Double(left.count), goal: .atMost(0, .value), note: left.joined(separator: ", "))
    #expect(!message.isEmpty)
    #expect(left.isEmpty, "Left running: \(left)")
  }

  /// A one-commit repository in a temporary folder, with `remote` as origin.
  static func smallRepository(remote: String) throws -> URL {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(
      "harnexit-perf-git-" + UUID().uuidString)
    let repo = base.appendingPathComponent("team")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    try "# Team\n".write(
      to: repo.appendingPathComponent("AGENTS.md"), atomically: true, encoding: .utf8)
    for arguments in [
      ["init", "-q", "-b", "main"], ["add", "AGENTS.md"],
      ["commit", "-q", "-m", "Start"], ["remote", "add", "origin", remote],
    ] {
      try setupGit(repo, arguments)
    }
    return repo
  }

  /// Runs Git for test setup only, without the user's Git configuration.
  static func setupGit(_ folder: URL, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = ["-C", folder.path] + arguments
    var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
    environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
    environment["GIT_CONFIG_NOSYSTEM"] = "1"
    environment["GIT_AUTHOR_NAME"] = "Perf"
    environment["GIT_AUTHOR_EMAIL"] = "perf@example.invalid"
    environment["GIT_COMMITTER_NAME"] = "Perf"
    environment["GIT_COMMITTER_EMAIL"] = "perf@example.invalid"
    process.environment = environment
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw PerfError("git \(arguments.joined(separator: " ")) failed")
    }
  }
}

final class Counter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  func add() { lock.withLock { count += 1 } }
  var value: Int { lock.withLock { count } }
}

/// Accepts TCP connections on 127.0.0.1 and never sends a byte.
final class SilentServer: @unchecked Sendable {
  let port: UInt16
  private let socket: Int32
  private let lock = NSLock()
  private var clients: [Int32] = []

  init() throws {
    let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    guard socket >= 0 else { throw PerfError("socket failed") }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    address.sin_port = 0
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(socket, $0, length) == 0 && listen(socket, 16) == 0
          && getsockname(socket, $0, &length) == 0
      }
    }
    guard bound else {
      close(socket)
      throw PerfError("bind failed")
    }
    port = UInt16(bigEndian: address.sin_port)
    self.socket = socket
    let listening = socket
    Thread { [self] in
      while true {
        let client = accept(listening, nil, nil)
        if client < 0 { return }
        lock.withLock { clients.append(client) }
      }
    }.start()
  }

  func stop() {
    close(socket)
    lock.withLock {
      for client in clients { close(client) }
      clients = []
    }
  }
}
