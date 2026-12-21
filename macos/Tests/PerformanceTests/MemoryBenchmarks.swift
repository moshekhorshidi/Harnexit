import AppKit
import HarnexitKit
import Testing

@testable import HarnexitApp

/// Memory, CPU, threads and open files. Run one workspace size per process for
/// clean numbers; scripts/test-performance does. The test runner itself uses
/// some memory, reported first, so these are close to but above the app's own.
@Suite(.serialized, .enabled(if: Perf.enabled)) struct MemoryBenchmarks {
  @Test @MainActor func footprintAndIdleCPU() async throws {
    Report.record(
      "Test process before opening a workspace", area: "Memory", unit: "MB",
      value: Resources.footprint(), note: "Included in every number below")
    for profile in Perf.profiles() {
      let peak = PeakFootprint()
      let model = Model()
      try await Load.open(model, profile.root)
      let screen = Screen(model)
      screen.frame()
      let entries = ProjectFile.index(model, servers: ServerFile.discover(profile.root)).count
      screen.show(model, .search)
      // The Search page builds its index and lists every file after its first
      // frame, so keep drawing until that's done, as the app's run loop would.
      for _ in 0..<60 {
        try await Task.sleep(for: .milliseconds(50))
        screen.frame()
      }
      let high = peak.stop()
      try await Task.sleep(for: .seconds(1))
      Report.record(
        "Peak memory while opening", area: "Memory", profile: profile.name, unit: "MB",
        value: high, note: "Sampled every 5 ms from a background thread")
      Report.record(
        "Memory with the workspace open", area: "Memory", profile: profile.name, unit: "MB",
        value: Resources.footprint(), goal: Budget.memory(profile.size),
        note: "Window and Search page, listing all \(entries) search entries")

      let cpu = Resources.cpuTime()
      try await Task.sleep(for: .seconds(5))
      let busy = (Resources.cpuTime() - cpu) / 5_000 * 100
      Report.record(
        "Idle CPU with the workspace open", area: "CPU", profile: profile.name, unit: "%",
        value: busy, goal: .atMost(1, .value),
        note: "5 s with nothing to do; the window isn't on screen, so drawing isn't included")
      screen.close()
    }
  }

  /// Closing a workspace releases it. A model that stays alive points to a
  /// retain cycle.
  @Test @MainActor func modelIsReleased() async throws {
    guard let profile = Perf.profiles().first else { return }
    weak var plain: Model?
    weak var shown: Model?
    do {
      let model = Model()
      try await Load.open(model, profile.root)
      plain = model
    }
    do {
      let model = Model()
      try await Load.open(model, profile.root)
      let screen = Screen(model)
      for section in SectionID.benchmarked { screen.show(model, section) }
      screen.close()
      shown = model
    }
    for _ in 0..<40 where plain != nil || shown != nil {
      try await Task.sleep(for: .milliseconds(50))
    }
    Report.record(
      "Workspace model kept after closing", area: "Memory", profile: profile.name, unit: "count",
      value: Double((plain == nil ? 0 : 1) + (shown == nil ? 0 : 1)), goal: .atMost(0, .value),
      note: "Without a window: \(plain == nil ? "released" : "kept"); after showing every page: "
        + (shown == nil ? "released" : "kept"))
    #expect(plain == nil)
  }

  /// 100 refreshes and 100 project switches should leave memory, threads and
  /// open files where they were.
  @Test @MainActor func repeatedWork() async throws {
    let profiles = Perf.profiles().filter { ["small", "medium", "large"].contains($0.size) }
    guard let target = profiles.last else { return }
    let model = Model()
    try await Load.open(model, target.root)
    for _ in 0..<5 { try await Load.refresh(model) }
    let before = (Resources.footprint(), Resources.threads(), Resources.openFiles())
    var refreshes: [Double] = []
    for _ in 0..<100 { refreshes.append(try await Load.refresh(model)) }
    Report.record(
      "Refresh workspace", area: "Startup", profile: target.name, stats: Stats(refreshes),
      goal: Budget.indexing(target.size), note: "100 refreshes in a row")
    record("100 refreshes", target.name, before)

    guard profiles.count > 1 else { return }
    let pair = [profiles[0], profiles[profiles.count - 1]]
    let start = (Resources.footprint(), Resources.threads(), Resources.openFiles())
    var switches: [Double] = []
    for round in 0..<100 { switches.append(try await Load.open(model, pair[round % 2].root)) }
    Report.record(
      "Switch project", area: "Startup", profile: pair.map(\.name).joined(separator: "/"),
      stats: Stats(switches), note: "100 switches between two workspaces")
    record("100 project switches", pair.map(\.name).joined(separator: "/"), start)
  }

  /// After the largest workspace, opening a small one should give memory back.
  @Test @MainActor func memoryReturnsAfterLargeWorkspace() async throws {
    let profiles = Perf.profiles()
    guard profiles.count > 1, let small = profiles.first, let large = profiles.last else { return }
    let model = Model()
    try await Load.open(model, small.root)
    let base = Resources.footprint()
    try await Load.open(model, large.root)
    let loaded = Resources.footprint()
    try await Load.open(model, small.root)
    try await Task.sleep(for: .seconds(1))
    let after = Resources.footprint()
    Report.record(
      "Memory kept after closing the largest workspace", area: "Memory",
      profile: large.name + "→" + small.name, unit: "MB", value: after - base,
      goal: .atMost(max(25, (loaded - base) * 0.25), .value),
      note: "\(Int(base)) MB with \(small.name), \(Int(loaded)) MB with \(large.name), "
        + "\(Int(after)) MB after going back")
  }

  private func record(_ label: String, _ profile: String, _ before: (Double, Int, Int)) {
    Report.record(
      "Memory growth over " + label, area: "Memory", profile: profile, unit: "MB",
      value: Resources.footprint() - before.0, goal: Budget.growth)
    Report.record(
      "Threads added over " + label, area: "Memory", profile: profile, unit: "count",
      value: Double(Resources.threads() - before.1), goal: .atMost(4, .value))
    Report.record(
      "Open files added over " + label, area: "Memory", profile: profile, unit: "count",
      value: Double(Resources.openFiles() - before.2), goal: .atMost(0, .value))
  }
}
