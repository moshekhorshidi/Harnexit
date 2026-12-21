import Darwin
import Foundation
import Testing

/// Opt-in performance measurements. `scripts/test-performance` generates the
/// synthetic workspaces, sets these variables and turns the results into a report.
///
/// - `HARNEXIT_PERF=1` runs the benchmarks. Without it every benchmark is skipped.
/// - `HARNEXIT_PERF_WORKSPACES` is the folder that holds the generated workspaces.
/// - `HARNEXIT_PERF_PROFILES` lists the sizes to measure, such as `small,medium,large`.
/// - `HARNEXIT_PERF_REPORT` is a JSON Lines file that receives one record per metric.
/// - `HARNEXIT_PERF_ITERATIONS` sets the repetitions for timed samples (default 7).
enum Perf {
  static let environment = ProcessInfo.processInfo.environment
  static let enabled = environment["HARNEXIT_PERF"] == "1"
  static let iterations = max(3, Int(environment["HARNEXIT_PERF_ITERATIONS"] ?? "") ?? 7)
  static let folder = environment["HARNEXIT_PERF_WORKSPACES"].map {
    URL(fileURLWithPath: $0, isDirectory: true)
  }
  static let report = environment["HARNEXIT_PERF_REPORT"].map { URL(fileURLWithPath: $0) }
  static let selected = Set(
    (environment["HARNEXIT_PERF_PROFILES"] ?? "small,medium,large,very-large")
      .split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) })
  static let sizes = ["small", "medium", "large", "very-large", "stress"]

  /// Generated workspaces in size order, limited to the requested sizes.
  static func profiles(git: Bool = false) -> [Profile] {
    sizes.filter(selected.contains).compactMap { workspace(git ? $0 + "-git" : $0) }
  }

  static func workspace(_ name: String) -> Profile? {
    guard let folder else { return nil }
    let root = folder.appendingPathComponent(name, isDirectory: true)
    guard
      let data = try? Data(contentsOf: root.appendingPathComponent(".perf-manifest.json")),
      let manifest = try? JSONDecoder().decode(Manifest.self, from: data)
    else { return nil }
    return Profile(name: name, root: root, manifest: manifest)
  }

  /// A disposable copy for benchmarks that change files.
  static func copy(_ profile: Profile) throws -> URL {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(
      "harnexit-perf-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let copy = base.appendingPathComponent(profile.name, isDirectory: true)
    try FileManager.default.copyItem(at: profile.root, to: copy)
    return copy
  }

  static func discard(_ copy: URL) {
    try? FileManager.default.removeItem(at: copy.deletingLastPathComponent())
  }
}

struct Profile: CustomStringConvertible, Sendable {
  let name: String
  let root: URL
  let manifest: Manifest
  var description: String { name }
  /// The size this workspace represents, such as large for large-git.
  var size: String { manifest.profile }
}

struct Manifest: Decodable, Sendable {
  struct Git: Decodable, Sendable {
    let tracked: Int
    let changed: Int
    let untracked: Int
    let incoming: Int
    let origin: String
  }
  let profile: String
  let files: Int
  let bytes: Int
  let skills: [String: Int]
  let skillBundles: Int
  let context: [String: Int]
  let servers: [String: Int]
  let corrupt: Bool
  let git: Git?
}

// MARK: Timing

/// Timed samples in milliseconds.
struct Stats: Sendable {
  let samples: [Double]
  init(_ values: [Double]) { samples = values.sorted() }
  var median: Double { percentile(50) }
  var p95: Double { percentile(95) }
  var min: Double { samples.first ?? 0 }
  var max: Double { samples.last ?? 0 }
  /// Nearest-rank percentile.
  func percentile(_ value: Double) -> Double {
    guard !samples.isEmpty else { return 0 }
    let rank = Int((value / 100 * Double(samples.count)).rounded(.up))
    return samples[Swift.min(samples.count - 1, Swift.max(0, rank - 1))]
  }
}

extension Duration {
  var milliseconds: Double {
    Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
  }
}

/// Runs `body` once and returns its result with the elapsed milliseconds.
func timed<T>(_ body: () throws -> T) rethrows -> (T, Double) {
  let clock = ContinuousClock()
  let start = clock.now
  let value = try body()
  return (value, (clock.now - start).milliseconds)
}

func timedAsync<T>(_ body: () async throws -> T) async rethrows -> (T, Double) {
  let clock = ContinuousClock()
  let start = clock.now
  let value = try await body()
  return (value, (clock.now - start).milliseconds)
}

/// Repeats `body` after `warmup` untimed runs, so caches and lazy setup don't
/// count, and returns the timed samples.
func sample(iterations: Int = Perf.iterations, warmup: Int = 1, _ body: () throws -> Void)
  rethrows -> Stats
{
  for _ in 0..<warmup { try body() }
  var values: [Double] = []
  for _ in 0..<iterations { values.append(try timed(body).1) }
  return Stats(values)
}

func sample(
  iterations: Int = Perf.iterations, warmup: Int = 1, _ body: () async throws -> Void
) async rethrows -> Stats {
  for _ in 0..<warmup { try await body() }
  var values: [Double] = []
  for _ in 0..<iterations { values.append(try await timedAsync(body).1) }
  return Stats(values)
}

// MARK: Report

/// What a measurement is compared with. Targets come from the production
/// performance checklist in docs/performance.md.
enum Goal: Sendable {
  /// Recorded for the baseline, with no target.
  case info
  /// The statistic must not exceed the limit.
  case atMost(Double, Statistic)
  /// The statistic must reach the limit.
  case atLeast(Double, Statistic)
  /// The behaviour the target needs doesn't exist yet.
  case gap

  enum Statistic: String, Sendable {
    case median, p95, max, value
  }
}

enum Report {
  private static let lock = NSLock()

  /// Records one metric in the report and prints a summary line.
  @discardableResult
  static func record(
    _ metric: String, area: String, profile: String? = nil, unit: String = "ms",
    stats: Stats? = nil, value: Double? = nil, goal: Goal = .info, note: String = ""
  ) -> Bool {
    func measured(_ statistic: Goal.Statistic) -> Double? {
      switch statistic {
      case .median: return stats?.median ?? value
      case .p95: return stats?.p95 ?? value
      case .max: return stats?.max ?? value
      case .value: return value ?? stats?.median
      }
    }
    var row: [String: Any] = [
      "metric": metric, "area": area, "unit": unit, "note": note,
      "timestamp": ISO8601DateFormatter().string(from: Date()),
    ]
    if let profile { row["profile"] = profile }
    if let suite = Perf.environment["HARNEXIT_PERF_SUITE"] { row["suite"] = suite }
    if let stats {
      row["median"] = rounded(stats.median)
      row["p95"] = rounded(stats.p95)
      row["min"] = rounded(stats.min)
      row["max"] = rounded(stats.max)
      row["samples"] = stats.samples.count
    }
    if let value { row["value"] = rounded(value) }
    var passed = true
    switch goal {
    case .info:
      row["status"] = "info"
    case .gap:
      row["status"] = "gap"
      passed = false
    case .atMost(let limit, let statistic), .atLeast(let limit, let statistic):
      let atMost: Bool
      if case .atMost = goal { atMost = true } else { atMost = false }
      let actual = measured(statistic) ?? .nan
      passed = atMost ? actual <= limit : actual >= limit
      row["target"] = limit
      row["comparison"] = atMost ? "<=" : ">="
      row["statistic"] = statistic.rawValue
      row["status"] = passed ? "pass" : "fail"
    }
    let line = [
      "PERF", row["status"] as? String ?? "", area, metric, profile ?? "-",
      stats.map { "p50=\(rounded($0.median)) p95=\(rounded($0.p95))" }
        ?? value.map { "value=\(rounded($0))" } ?? "",
      unit, note,
    ].joined(separator: " | ")
    print(line)
    lock.withLock {
      guard let report = Perf.report,
        let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
      else { return }
      if !FileManager.default.fileExists(atPath: report.path) {
        FileManager.default.createFile(atPath: report.path, contents: nil)
      }
      if let handle = try? FileHandle(forWritingTo: report) {
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data + Data("\n".utf8))
      }
    }
    return passed
  }

  private static func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }
}

// MARK: Resources

enum Resources {
  /// Physical footprint in MB, the number Activity Monitor shows as Memory.
  static func footprint() -> Double {
    Double(usage()?.ri_phys_footprint ?? 0) / 1_048_576
  }

  /// CPU time used by this process so far, in milliseconds.
  static func cpuTime() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func ms(_ time: timeval) -> Double {
      Double(time.tv_sec) * 1000 + Double(time.tv_usec) / 1000
    }
    return ms(usage.ru_utime) + ms(usage.ru_stime)
  }

  private static func usage() -> rusage_info_v4? {
    var info = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
        proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
      }
    }
    return result == 0 ? info : nil
  }

  static func threads() -> Int {
    var list: thread_act_array_t?
    var count: mach_msg_type_number_t = 0
    guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return -1 }
    for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[index]) }
    vm_deallocate(
      mach_task_self_, vm_address_t(UInt(bitPattern: list)),
      vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
    return Int(count)
  }

  static func openFiles() -> Int {
    (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? -1
  }

  /// Git processes started since `start` that are still around: children of
  /// this process, or helpers such as git-remote-https left behind when their
  /// parent was stopped, which the system then adopts.
  static func gitProcesses(since start: Date) -> [String] {
    let capacity = Int(proc_listallpids(nil, 0)) + 64
    var pids = [pid_t](repeating: 0, count: capacity)
    let count = Int(proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride)))
    var found: [String] = []
    for pid in pids.prefix(max(0, count)) where pid > 0 {
      var info = proc_bsdinfo()
      let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
      guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { continue }
      let name = withUnsafeBytes(of: info.pbi_comm) {
        String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
      }
      let started = Date(
        timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
      guard name.hasPrefix("git"), started >= start,
        info.pbi_ppid == UInt32(getpid()) || info.pbi_ppid == 1
      else { continue }
      found.append("\(name) (\(pid))")
    }
    return found
  }
}

/// Samples the footprint in the background and keeps the highest value, so a
/// short spike during an operation is caught.
final class PeakFootprint: @unchecked Sendable {
  private let lock = NSLock()
  private var running = true
  private var peak: Double
  let start: Double

  init() {
    start = Resources.footprint()
    peak = start
    let thread = Thread { [self] in
      while lock.withLock({ running }) {
        let now = Resources.footprint()
        lock.withLock { peak = Swift.max(peak, now) }
        usleep(5_000)
      }
    }
    thread.start()
  }

  /// The highest footprint seen, in MB.
  func stop() -> Double {
    lock.withLock {
      running = false
      return Swift.max(peak, Resources.footprint())
    }
  }
}

/// Measures how long the main thread takes to answer, every 5 ms, from a
/// background thread. The worst answer is the longest stall the user would see.
final class MainThreadWatchdog: @unchecked Sendable {
  private let lock = NSLock()
  private var running = true
  private var worst = 0.0

  init() {
    let thread = Thread { [self] in
      let clock = ContinuousClock()
      while lock.withLock({ running }) {
        let start = clock.now
        let answered = DispatchSemaphore(value: 0)
        DispatchQueue.main.async { answered.signal() }
        answered.wait()
        let latency = (clock.now - start).milliseconds
        lock.withLock { worst = Swift.max(worst, latency) }
        usleep(5_000)
      }
    }
    thread.start()
  }

  /// The longest main-thread stall, in milliseconds.
  func stop() -> Double {
    lock.withLock {
      running = false
      return worst
    }
  }
}
