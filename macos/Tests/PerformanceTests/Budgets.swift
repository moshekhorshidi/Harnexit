/// Targets from the production performance checklist (docs/performance.md).
/// Profiles: small 100, medium 1,000, large 10,000, very-large 50,000 and
/// stress 100,000 files. Stress runs are recorded without a target.
enum Budget {
  /// Initial indexing: under 3 s for 10,000 files and 15 s for 50,000.
  static func indexing(_ size: String) -> Goal {
    switch size {
    case "very-large": return .atMost(15_000, .median)
    case "stress": return .info
    default: return .atMost(3_000, .median)
    }
  }

  /// Search processing, measured apart from any typing delay: under 100 ms
  /// for 10,000 files and 300 ms for 50,000.
  static func search(_ size: String) -> Goal {
    switch size {
    case "very-large": return .atMost(300, .p95)
    case "stress": return .info
    default: return .atMost(100, .p95)
    }
  }

  /// Tab switching and file selection: under 100 ms.
  static func interaction(_ size: String) -> Goal {
    size == "stress" ? .info : .atMost(100, .p95)
  }

  /// No main-thread stall longer than 250 ms.
  static func stall(_ size: String) -> Goal {
    size == "stress" ? .info : .atMost(250, .max)
  }

  /// Idle memory: under 150 MB for a small workspace and 500 MB with 50,000 files.
  static func memory(_ size: String) -> Goal {
    switch size {
    case "small", "medium": return .atMost(150, .value)
    case "large", "very-large": return .atMost(500, .value)
    default: return .info
    }
  }

  /// Memory growth over 100 repeated operations, which should come back to
  /// where it started apart from caches.
  static let growth = Goal.atMost(25, .value)
}
