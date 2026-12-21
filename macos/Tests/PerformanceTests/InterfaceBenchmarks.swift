import AppKit
import HarnexitKit
import SwiftUI
import Testing

@testable import HarnexitApp

/// Drawing the app's pages with large workspaces. A tab switch swaps the page
/// inside one window, as the app does. A page in a new window is the upper bound.
@Suite(.serialized, .enabled(if: Perf.enabled)) struct InterfaceBenchmarks {
  @Test @MainActor func tabSwitching() async throws {
    let profiles = Perf.profiles()
    guard let first = profiles.first else { return }
    // Build every page once, so one-time setup such as fonts doesn't count.
    let warm = Model()
    try await Load.open(warm, first.root)
    let warmup = Screen(warm)
    let warmPages = PageScreen(warm)
    for section in SectionID.benchmarked {
      warmup.show(warm, section)
      warmPages.show(section)
    }
    warmup.close()
    warmPages.close()

    for profile in profiles {
      let model = Model()
      try await Load.open(model, profile.root)

      // A tab switch: the window and its hosting view stay, the page changes.
      // Between switches the main actor gets a turn, as the app's run loop gives
      // it, so work the pages queue (such as a .task) runs instead of piling up.
      let pages = PageScreen(model)
      var switches: [Double] = []
      var slowest = (0.0, "")
      for section in SectionID.benchmarked {
        var times: [Double] = []
        for _ in 0..<3 {
          pages.show(.home)
          try await Task.sleep(for: .milliseconds(5))
          times.append(pages.show(section))
          try await Task.sleep(for: .milliseconds(5))
        }
        switches += times
        let median = Stats(times).median
        if median > slowest.0 { slowest = (median, section.benchmarkName) }
      }
      Report.record(
        "Tab switch", area: "Interface", profile: profile.name, stats: Stats(switches),
        goal: Budget.interaction(profile.size),
        note: "From Home to each of \(SectionID.benchmarked.count) pages, first frame, sidebar "
          + "not included; slowest \(slowest.1) at \(Int(slowest.0)) ms")

      // Switching tabs should leave memory where it was. The first 100 switches can
      // raise the allocator's high-water mark; a leak keeps growing in the next 100.
      func hundredSwitches() async throws -> Double {
        let before = Resources.footprint()
        for round in 0..<100 {
          pages.show(SectionID.benchmarked[round % SectionID.benchmarked.count])
          try await Task.sleep(for: .milliseconds(5))
        }
        pages.show(.home)
        try await Task.sleep(for: .milliseconds(300))
        return Resources.footprint() - before
      }
      let first = try await hundredSwitches()
      let next = try await hundredSwitches()
      Report.record(
        "Memory growth over 100 tab switches", area: "Memory", profile: profile.name,
        unit: "MB", value: next, goal: Budget.growth,
        note: String(format: "The next 100 after a first 100, which added %.1f MB", first))
      pages.close()

      // The whole window built from scratch for each page, an upper bound.
      let screen = Screen(model)
      var rebuilt: [Double] = []
      for section in SectionID.benchmarked { rebuilt.append(screen.show(model, section)) }
      Report.record(
        "Page in a new window", area: "Interface", profile: profile.name, stats: Stats(rebuilt),
        note: "Window, sidebar and page built from scratch for each page")
      screen.close()
    }
  }

  /// The window keeps drawing while a workspace opens, and the first frame
  /// with the new data is the stall the user sees when indexing finishes.
  @Test @MainActor func framesWhileIndexing() async throws {
    for profile in Perf.profiles() {
      let model = Model()
      let screen = Screen(model)
      screen.frame()
      let watchdog = MainThreadWatchdog()
      let version = model.contextVersion
      var frames: [Double] = []
      model.open(profile.root)
      if let request = model.trustRequest { model.openWithoutGit(request) }
      let clock = ContinuousClock()
      let start = clock.now
      while model.contextVersion == version && model.error == nil
        && clock.now - start < .seconds(900)
      {
        frames.append(timed { screen.frame() }.1)
        try await Task.sleep(for: .milliseconds(16))
      }
      let arrival = timed { screen.frame() }.1
      let stall = watchdog.stop()
      Report.record(
        "Frame time while indexing", area: "Interface", profile: profile.name,
        stats: Stats(frames.isEmpty ? [0] : frames), goal: Budget.stall(profile.size),
        note: "\(frames.count) frames drawn while the workspace loaded")
      Report.record(
        "First frame with the loaded workspace", area: "Interface", profile: profile.name,
        value: arrival, goal: Budget.interaction(profile.size), note: "Home page")
      Report.record(
        "Longest main-thread stall while opening", area: "Interface", profile: profile.name,
        value: stall, goal: Budget.stall(profile.size),
        note: "Measured from a background thread every 5 ms")
      screen.close()
    }
  }

  /// Measure stalls while the background index finishes and the first results appear.
  @Test @MainActor func searchPageWork() async throws {
    for profile in Perf.profiles() {
      let model = Model()
      try await Load.open(model, profile.root)
      let pages = PageScreen(model)
      try await Task.sleep(for: .milliseconds(200))
      let memory = Resources.footprint()
      let cpu = Resources.cpuTime()
      let watchdog = MainThreadWatchdog()
      pages.show(.search)
      // Draws every 50 ms for 5 s, as the app's run loop would, while the page works.
      for _ in 0..<100 {
        try await Task.sleep(for: .milliseconds(50))
        pages.frame()
      }
      let stall = watchdog.stop()
      let used = Resources.cpuTime() - cpu
      Report.record(
        "Search page, longest main-thread stall after opening", area: "Interface",
        profile: profile.name, value: stall, goal: Budget.stall(profile.size),
        note: String(format: "Nothing typed; %.0f ms of CPU in the 5 s after it opened", used))
      Report.record(
        "Memory added by the Search page", area: "Memory", profile: profile.name, unit: "MB",
        value: Resources.footprint() - memory, note: "Index and first results")
      pages.close()
    }
  }

  /// Selecting a file shows its contents. This times reading the preview, the
  /// part that grows with file size.
  @Test @MainActor func fileSelection() async throws {
    for profile in Perf.profiles() {
      let model = Model()
      try await Load.open(model, profile.root)
      guard let items = model.context?.items.filter({ !$0.isFolder }), !items.isEmpty else {
        continue
      }
      let largest = items.sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }.prefix(5)
      let picks =
        Array(largest)
        + stride(from: 0, to: items.count, by: max(1, items.count / 25))
        .map { items[$0] }
      var times: [Double] = []
      for item in picks {
        times.append(timed { _ = try? contextPreview(home: profile.root, item: item) }.1)
      }
      Report.record(
        "File selection, read preview", area: "Interface", profile: profile.name,
        stats: Stats(times), goal: Budget.interaction(profile.size),
        note: "\(picks.count) files including the 5 largest; largest "
          + "\((largest.first?.bytes ?? 0) / 1024) KB")
    }
  }
}
