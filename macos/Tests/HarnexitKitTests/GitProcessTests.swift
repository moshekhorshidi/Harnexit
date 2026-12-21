import Foundation
import Testing

@testable import HarnexitKit

/// The share review starts Git once per file, so every run must give back the
/// files it opens: an app opened from Finder may have only 256 open at once.
@Suite struct GitProcessTests {
  @Test func gitRunsCloseTheirFiles() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let git = Git(root: root)
    try git.run(["init", "-q", "-b", "main"])
    func openFiles() -> Int {
      (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? 0
    }
    try git.run(["rev-parse", "--git-dir"])
    let before = openFiles()
    // In a repository each run starts two Git processes: a configuration check, then the command.
    for _ in 0..<100 { try git.run(["rev-parse", "--git-dir"]) }
    // Other suites run at the same time and open files of their own, so allow
    // some noise. A leak adds four files per run.
    #expect(openFiles() - before < 100)
  }

  /// One argument per file would pass the 4,096 arguments a process can be
  /// started with, and the app would quit, so a first share of a large skills
  /// folder must still go through as one commit.
  @Test func sharesThousandsOfFilesInOneCommit() throws {
    for (key, value) in [
      ("GIT_CONFIG_GLOBAL", "/dev/null"), ("GIT_CONFIG_NOSYSTEM", "1"),
      ("GIT_AUTHOR_NAME", "Lead"), ("GIT_AUTHOR_EMAIL", "lead@example.com"),
      ("GIT_COMMITTER_NAME", "Lead"), ("GIT_COMMITTER_EMAIL", "lead@example.com"),
    ] {
      setenv(key, value, 1)
    }
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let origin = base.appendingPathComponent("origin.git")
    let lead = base.appendingPathComponent("lead")
    try Git(root: base).run(["init", "-q", "--bare", "-b", "main", origin.path])
    try Git(root: base).run(["clone", "-q", origin.path, lead.path])
    try Data("# Team\n".utf8).write(to: lead.appendingPathComponent("AGENTS.md"))
    try Git(root: lead).run(["add", "-A"])
    try Git(root: lead).run(["commit", "-q", "-m", "Start"])
    try Git(root: lead).run(["push", "-q", "-u", "origin", "main"])
    let rules = lead.appendingPathComponent(".claude/rules")
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    for index in 0..<4_200 {
      try Data("Rule \(index)\n".utf8).write(to: rules.appendingPathComponent("rule-\(index).md"))
    }
    let paths = try TeamRepo.status(lead).shareable.map(\.path)
    #expect(paths.count == 4_200)
    _ = try TeamRepo.share(lead, paths: paths, message: "Team rules", branch: "harnexit/rules")
    let committed = try Git(root: lead).text(["show", "--name-only", "--format=", "HEAD"])
    #expect(committed.split(separator: "\n").count == 4_200)
    let pushed = try Git(root: origin).text(["rev-parse", "--verify", "refs/heads/harnexit/rules"])
    #expect(pushed == (try Git(root: lead).text(["rev-parse", "HEAD"])))
  }
}
