import Foundation
import HarnexitKit
import Testing

@testable import HarnexitApp

private func scan(_ root: URL) throws -> WorkspaceDoctor {
  let rows = try discover(home: root)
  return try WorkspaceDoctor.scan(
    home: root, installations: rows, context: discoverContext(home: root, installations: rows))
}

@Test func demoIsIndependentAndDiagnosticsExcludeContent() throws {
  let root = try Model.createDemo()
  defer { try? FileManager.default.removeItem(at: root) }
  let original = try scan(root)
  #expect(original.skills == 2)
  #expect(original.findings.filter { $0.category == .duplicate }.count == 2)
  #expect(original.servers == 1)
  let doc = root.appendingPathComponent("AGENTS.md")
  let value = UUID().uuidString
  let text = "password = \"" + value + "\"\n[missing](absent.md)\n[ignored](https://example.org)"
  try Data(text.utf8).write(to: doc)
  try Data("Override".utf8).write(to: root.appendingPathComponent("AGENTS.override.md"))
  try Data("{".utf8).write(to: root.appendingPathComponent(".mcp.json"))
  let report = try scan(root)
  #expect(report.priority == .critical)
  let kinds = Set(report.findings.map(\.category))
  #expect(kinds.isSuperset(of: [.credentials, .missing, .override, .invalid, .duplicate]))
  #expect(!report.summary.contains(root.path))
  #expect(!report.summary.contains("absent.md"))
  #expect(!report.summary.contains(value))
  #expect(!report.summary.contains("AGENTS.md"))
  #expect(try Data(contentsOf: doc) == Data(text.utf8))
  #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(".harnexit").path))
}

@Test func sharedSkillIsCountedOnceAndLinkedFilesAreSkipped() throws {
  let root = try Model.createDemo()
  defer { try? FileManager.default.removeItem(at: root) }
  try FileManager.default.removeItem(at: root.appendingPathComponent(".claude"))
  let link = root.appendingPathComponent("CLAUDE.md")
  try FileManager.default.createSymbolicLink(
    at: link, withDestinationURL: root.appendingPathComponent("AGENTS.md"))
  let report = try scan(root)
  #expect(report.skills == 1)
  #expect(!report.findings.contains { $0.category == .duplicate })
  #expect(report.findings.contains { $0.category == .skipped && $0.path == "CLAUDE.md" })
}

@Test @MainActor func droppedSkillRequiresReview() async throws {
  let root = try Model.createDemo()
  defer { try? FileManager.default.removeItem(at: root) }
  let model = Model()
  model.home = root
  model.installations = try discover(home: root)
  #expect(!model.handleDrop([]))
  #expect(model.handleDrop([root.appendingPathComponent(".claude/skills/review/SKILL.md")]))
  let deadline = ContinuousClock.now + .seconds(5)
  while model.busy && ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(model.review?.plans.count == 1)
  #expect(try Library(home: root).state().assets.isEmpty)
}

@Test @MainActor func restoredWorkspaceDoesNotRestoreGitTrust() async throws {
  let root = try Model.createDemo()
  let suite = "Harnexit.tests." + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer {
    defaults.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: root)
  }
  try FileManager.default.createDirectory(
    at: root.appendingPathComponent(".git"), withIntermediateDirectories: false)
  defaults.set(root.path, forKey: Model.lastKey)
  defaults.set(false, forKey: Model.resumeKey)
  let disabled = Model()
  disabled.restoreSession(defaults: defaults)
  #expect(disabled.home == nil && !disabled.busy)
  defaults.set(true, forKey: Model.resumeKey)
  let model = Model()
  model.restoreSession(defaults: defaults)
  let deadline = ContinuousClock.now + .seconds(5)
  while model.busy && ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(20))
  }
  #expect(model.home?.path == root.path)
  #expect(model.repo == nil && model.trustRequest == nil && !model.fetching)
  defaults.set(root.appendingPathComponent("missing").path, forKey: Model.lastKey)
  let missing = Model()
  missing.restoreSession(defaults: defaults)
  #expect(!missing.busy && missing.home == nil && missing.message.contains("unavailable"))
}

@Test @MainActor func activityCancellationIsNotAnError() async throws {
  let model = Model()
  model.runGit("Test transfer") { token in
    let deadline = ContinuousClock.now + .seconds(2)
    while !token.isCancelled && ContinuousClock.now < deadline {
      Thread.sleep(forTimeInterval: 0.01)
    }
    if token.isCancelled { throw CancellationError() }
  } done: {
    Issue.record("Cancelled transfer unexpectedly finished")
  }
  #expect(model.busy && model.cancellable != nil)
  model.cancelOperation()
  model.cancelOperation()
  #expect(model.cancelRequested)
  let deadline = ContinuousClock.now + .seconds(3)
  while model.busy && ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(10))
  }
  #expect(!model.busy && model.cancellable == nil && !model.cancelRequested)
  #expect(model.error == nil && model.message == "Test transfer cancelled.")
}

@Test @MainActor func healthSummaryAndComparison() async throws {
  let root = try Model.createDemo()
  defer { try? FileManager.default.removeItem(at: root) }
  let model = Model()
  model.home = root
  model.installations = try discover(home: root)
  model.context = try discoverContext(home: root, installations: model.installations)
  await model.scanHealth()
  let report = try #require(model.healthReport)
  #expect(report.needsAttention)
  let duplicate = try #require(report.findings.first { $0.category == .duplicate })
  let pair = HealthComparison(home: root, item: duplicate, findings: report.findings)
  #expect(pair.alternatives.count == 1)
  #expect(pair.alternatives.first != pair.id)
  model.dismissedFindings.insert(duplicate)
  model.contextVersion += 1
  #expect(model.dismissedFindings.contains(duplicate))
  await model.scanHealth()
  #expect(model.dismissedFindings.contains(duplicate))
  model.home = nil
  #expect(model.dismissedFindings.isEmpty)
  model.contextVersion += 1
  #expect(model.healthReport == nil)
  #expect(model.doctorTask == nil)
}

@Test func healthSearchAliases() {
  for key in ["doctor", "Health", "audit", "diagnostics"] {
    #expect(PaletteCommand.filtered(key, canRefresh: false, busy: false).contains(.page(.doctor)))
  }
}
