import Foundation
import HarnexitKit
import Testing

@testable import HarnexitApp

/// Startup and indexing: how long a workspace takes to read, and whether
/// everything in it is found.
@Suite(.serialized, .enabled(if: Perf.enabled)) struct DiscoveryBenchmarks {
  @Test func skillDiscovery() throws {
    for profile in Perf.profiles() {
      var rows: [Installation] = []
      let stats = try sample(iterations: iterations(profile)) {
        rows = try discover(home: profile.root)
      }
      Report.record(
        "Skill discovery", area: "Indexing", profile: profile.name, stats: stats,
        note: "discover(home:) for every harness")

      // Every generated skill should be listed under its root.
      var found: [String: Set<String>] = [:]
      for row in rows {
        for skill in row.skills {
          found[skill.root.rawValue + "/skills", default: []].insert(skill.id)
        }
      }
      let expected = profile.manifest.skills.values.reduce(0, +)
      let listed = profile.manifest.skills.keys.reduce(0) { $0 + (found[$1]?.count ?? 0) }
      let missing = profile.manifest.skills.compactMap { root, count -> String? in
        let seen = found[root]?.count ?? 0
        return seen < count ? "\(root) \(seen)/\(count)" : nil
      }.sorted()
      let issues = Set(rows.flatMap(\.issues).map(\.message)).sorted()
      Report.record(
        "Skills found", area: "Capacity", profile: profile.name, unit: "%",
        value: percent(listed, expected), goal: .atLeast(100, .value),
        note: "\(listed) of \(expected) skills"
          + (missing.isEmpty ? "" : "; short: " + missing.joined(separator: ", "))
          + (issues.isEmpty ? "" : "; issues: " + issues.prefix(3).joined(separator: " | ")))
    }
  }

  @Test func contextDiscovery() throws {
    for profile in Perf.profiles() {
      var found: ContextInventory?
      let stats = try sample(iterations: iterations(profile)) {
        found = try discoverContext(home: profile.root)
      }
      let items = found?.items ?? []
      Report.record(
        "Context discovery", area: "Indexing", profile: profile.name, stats: stats,
        note: "discoverContext(home:): \(items.count) items")

      var counts: [String: Int] = [:]
      for item in items { counts[item.kind.rawValue, default: 0] += 1 }
      let expected = profile.manifest.context.values.reduce(0, +)
      let listed = profile.manifest.context.keys.reduce(0) {
        $0 + min(counts[$1] ?? 0, profile.manifest.context[$1] ?? 0)
      }
      let short = profile.manifest.context.compactMap { kind, count -> String? in
        (counts[kind] ?? 0) < count ? "\(kind) \(counts[kind] ?? 0)/\(count)" : nil
      }.sorted()
      let issues = Set((found?.issues ?? []).map { $0.message }).sorted()
      Report.record(
        "Context files found", area: "Capacity", profile: profile.name, unit: "%",
        value: percent(listed, expected), goal: .atLeast(100, .value),
        note: "\(listed) of \(expected) rules, commands, subagents and memory files"
          + (short.isEmpty ? "" : "; short: " + short.joined(separator: ", "))
          + (issues.isEmpty ? "" : "; issues: " + issues.prefix(3).joined(separator: " | ")))
    }
  }

  @Test func serverDiscovery() {
    for profile in Perf.profiles() {
      var files: [ServerFile] = []
      let stats = sample(iterations: iterations(profile)) {
        files = ServerFile.discover(profile.root)
      }
      let found = files.reduce(0) { $0 + $1.entries.count }
      let expected = profile.manifest.servers.values.reduce(0, +)
      Report.record(
        "MCP configuration discovery", area: "MCP", profile: profile.name, stats: stats,
        note: "\(found) server entries in \(files.count) files")
      Report.record(
        "MCP servers found", area: "Capacity", profile: profile.name, unit: "%",
        value: percent(found, expected), goal: .atLeast(100, .value),
        note: "\(found) of \(expected)")
    }
  }

  /// The whole open: skills, library and context, through the app's model,
  /// followed by the search index the Search page builds.
  @Test @MainActor func openWorkspace() async throws {
    for profile in Perf.profiles() {
      var loads: [Double] = []
      var totals: [Double] = []
      for round in 0...iterations(profile) {
        let model = Model()
        let load = try await Load.open(model, profile.root)
        let (_, index) = timed {
          _ = SearchIndex(ProjectFile.index(model, servers: ServerFile.discover(profile.root)))
        }
        // The first round warms the file system cache, like a second launch.
        if round > 0 {
          loads.append(load)
          totals.append(load + index)
        }
      }
      Report.record(
        "Open workspace", area: "Startup", profile: profile.name, stats: Stats(loads),
        note: "Model.open until the workspace is published")
      Report.record(
        "Initial indexing", area: "Startup", profile: profile.name, stats: Stats(totals),
        goal: Budget.indexing(profile.size),
        note: "Open workspace plus the search index, warm file cache")
    }
  }

  /// Malformed settings, invalid UTF-8, a FIFO, link loops, an unreadable
  /// folder and deep nesting must not stop the workspace from opening.
  @Test @MainActor func damagedWorkspaceOpens() async throws {
    guard let profile = Perf.workspace("corrupt") else { return }
    let model = Model()
    let load = try await Load.open(model, profile.root)
    let issues = (model.context?.issues.count ?? 0) + model.installations.flatMap(\.issues).count
    Report.record(
      "Open damaged workspace", area: "Startup", profile: profile.name, value: load,
      goal: Budget.indexing(profile.size),
      note: "\(issues) issues reported, \(model.context?.items.count ?? 0) items still listed")
    #expect(issues > 0)
    #expect((model.context?.items.count ?? 0) > 0)
  }

  /// A recent folder that was moved or deleted reports a problem at once.
  @Test @MainActor func missingWorkspaceFailsQuickly() async throws {
    let missing = FileManager.default.temporaryDirectory.appendingPathComponent(
      "harnexit-perf-missing-" + UUID().uuidString)
    let model = Model()
    let (failed, ms) = await timedAsync { () async -> Bool in
      do {
        try await Load.open(model, missing, limit: .seconds(30))
        return false
      } catch { return true }
    }
    Report.record(
      "Open a missing folder", area: "Startup", value: ms, goal: .atMost(100, .value),
      note: failed ? "reported: " + (model.error ?? "") : "opened without an error")
    #expect(failed)
  }

  private func iterations(_ profile: Profile) -> Int {
    switch profile.size {
    case "stress": return 3
    case "very-large": return min(Perf.iterations, 5)
    default: return Perf.iterations
    }
  }

  private func percent(_ part: Int, _ whole: Int) -> Double {
    whole == 0 ? 100 : Double(part) / Double(whole) * 100
  }
}
