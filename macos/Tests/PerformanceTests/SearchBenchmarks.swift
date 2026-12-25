import Foundation
import HarnexitKit
import Testing

@testable import HarnexitApp

/// Measure the cached search engine independently from the UI debounce.
@Suite(.serialized, .enabled(if: Perf.enabled)) struct SearchBenchmarks {
  static let queries: [(String, String)] = [
    ("common word", "review"),
    ("single letter", "e"),
    ("path", ".claude/rules/area-0"),
    ("file name", "SKILL.md"),
    ("not found", "zq-nothing-matches-this"),
    ("accented", "résumé"),
    ("long paste", String(repeating: "incident response runbook ", count: 40)),
  ]

  @Test @MainActor func searchIndexAndQueries() async throws {
    for profile in Perf.profiles() {
      let model = Model()
      try await Load.open(model, profile.root)
      let servers = ServerFile.discover(profile.root)
      var files: [ProjectFile] = []
      var index = SearchIndex([])
      let build = sample(iterations: 5) {
        files = ProjectFile.index(model, servers: servers)
        index = SearchIndex(files)
      }
      Report.record(
        "Build search index", area: "Search", profile: profile.name, stats: build,
        note: "\(files.count) searchable entries including normalized keys")

      let cycles = max(1, Int(Perf.environment["HARNEXIT_STABILITY_CYCLES"] ?? "") ?? 30)
      let baseline = index.groups.count
      var added = false
      let refresh = sample(iterations: cycles, warmup: 0) {
        added.toggle()
        if added {
          files.append(
            ProjectFile(name: "probe", path: "stability-probe.md", target: .git("probe")))
        } else {
          files.removeLast()
        }
        index = SearchIndex(files, previous: index)
        #expect(index.reusedGroupCount == baseline)
        #expect(index.groups.count == baseline + (added ? 1 : 0))
      }
      Report.record(
        "Incremental refresh", area: "Search", profile: profile.name, stats: refresh,
        goal: .atMost(1000, .p95), note: "Alternating insertion and deletion")
      for (label, query) in Self.queries {
        var matches = 0
        let stats = try sample { matches = (try index.results(query)).count }
        Report.record(
          "Search: " + label, area: "Search", profile: profile.name, stats: stats,
          goal: Budget.search(profile.size), note: "\(matches) result groups")
      }

      // Typing a query one letter at a time, then deleting it, without a delay
      // between keystrokes: each change filters the whole index again.
      let typed = "deploy pipeline"
      var keystrokes: [Double] = []
      for count in Array(1...typed.count) + Array((0..<typed.count).reversed()) {
        let query = String(typed.prefix(count))
        keystrokes.append(try timed { _ = (try index.results(query)) }.1)
      }
      Report.record(
        "Search while typing, per keystroke", area: "Search", profile: profile.name,
        stats: Stats(keystrokes), goal: Budget.search(profile.size),
        note:
          "\(keystrokes.count) keystrokes typed and deleted; raw engine timing excluding UI debounce"
      )

      // 100 searches in a row should leave memory where it was.
      let before = Resources.footprint()
      for round in 0..<100 {
        // Each keystroke is its own run loop turn in the app, which drains this pool.
        try autoreleasepool {
          _ = try index.results(Self.queries[round % Self.queries.count].1)
        }
      }
      Report.record(
        "Memory growth over 100 searches", area: "Memory", profile: profile.name, unit: "MB",
        value: Resources.footprint() - before, goal: Budget.growth)
    }
  }

  /// A search result opens the page that owns the file.
  @Test @MainActor func resultsOpenTheRightPage() async throws {
    guard let profile = Perf.profiles().first else { return }
    let model = Model()
    try await Load.open(model, profile.root)
    let files = ProjectFile.index(model, servers: ServerFile.discover(profile.root))
    var wrong = 0
    for file in files {
      switch (file.target, file.target.tab) {
      case (.context(let kind, _), .context(let tab)) where kind == tab: break
      case (.library, .library), (.harness, .harnesses), (.server, .mcp), (.git, .repo): break
      default: wrong += 1
      }
    }
    Report.record(
      "Results that open the wrong page", area: "Search", profile: profile.name, unit: "count",
      value: Double(wrong), goal: .atMost(0, .value), note: "\(files.count) results checked")
    #expect(wrong == 0)
  }
}
