import Foundation
import HarnexitKit
import Testing

/// Skill library operations in bulk, on a disposable copy of a workspace.
/// Ends by checking that every skill still has exactly the content it was
/// imported or saved with.
@Suite(.serialized, .enabled(if: Perf.enabled)) struct LibraryBenchmarks {
  /// The profile to copy. Bulk work depends on the library size more than the
  /// workspace size, so a 10,000-file workspace is the default.
  static var profile: Profile? {
    let name = Perf.environment["HARNEXIT_PERF_LIBRARY_PROFILE"] ?? "large"
    return Perf.workspace(name) ?? Perf.profiles().last
  }

  @Test func bulkLibraryOperations() throws {
    guard let profile = Self.profile else { return }
    let home = try Perf.copy(profile)
    defer { Perf.discard(home) }
    let count = Int(Perf.environment["HARNEXIT_PERF_LIBRARY_COUNT"] ?? "") ?? 300
    let rows = try discover(home: home)
    let names = Array(
      Set(
        rows.flatMap(\.skills).filter { $0.root == .claude && !$0.linked && !$0.path.contains("/") }
          .map(\.name)
      ).sorted().prefix(count))
    let library = try Library(home: home)
    let skills = home.appendingPathComponent(".claude/skills")

    // Import.
    var imports: [Double] = []
    var originals: [String: String] = [:]
    for name in names {
      originals[name] = try String(
        contentsOf: skills.appendingPathComponent(name).appendingPathComponent("SKILL.md"),
        encoding: .utf8)
      imports.append(
        try timed {
          let plan = try library.preview(
            name: name, harness: .claude, deploy: false, source: .claude)
          try library.apply(plan)
        }.1)
    }
    Report.record(
      "Import skill into library", area: "Library", profile: profile.name, stats: Stats(imports),
      note: "\(names.count) skills, \(Int(imports.reduce(0, +))) ms in total")

    // Sync to another harness. Each preview checks every installed copy first.
    var syncs: [Double] = []
    var refused = 0
    for name in names.prefix(100) {
      do {
        syncs.append(
          try timed {
            let plan = try library.preview(name: name, harness: .codex, deploy: true)
            if plan.notice == nil { try library.apply(plan, confirmOverlap: true) }
          }.1)
      } catch { refused += 1 }
    }
    Report.record(
      "Sync skill to another harness", area: "Library", profile: profile.name,
      stats: Stats(syncs.isEmpty ? [0] : syncs),
      note: "\(syncs.count) synced to Codex, \(refused) refused as overlapping or changed")

    // Archive and unarchive, then Trash and restore, every entry.
    var archives: [Double] = []
    for asset in try library.state().assets {
      archives.append(try timed { try library.archive(asset, archived: true) }.1)
    }
    for asset in try library.state().assets {
      archives.append(try timed { try library.archive(asset, archived: false) }.1)
    }
    Report.record(
      "Archive or unarchive skill", area: "Library", profile: profile.name,
      stats: Stats(archives), note: "\(archives.count) changes")

    var trash: [Double] = []
    let assets = try library.state().assets
    for asset in assets { trash.append(try timed { try library.moveToTrash(asset) }.1) }
    var restores: [Double] = []
    for asset in assets { restores.append(try timed { try library.restoreFromTrash(asset.id) }.1) }
    Report.record(
      "Move skill to Trash", area: "Library", profile: profile.name, stats: Stats(trash),
      note: "\(assets.count) skills")
    Report.record(
      "Restore skill from Trash", area: "Library", profile: profile.name, stats: Stats(restores),
      note: "\(assets.count) skills")

    // A very large SKILL.md: open it in the editor and save a change.
    if let large = rows.flatMap(\.skills).first(where: { $0.name == "huge-reference-manual" }) {
      let plan = try library.preview(
        name: large.name, harness: .claude, deploy: false, source: .claude)
      try library.apply(plan)
      let ((baseline, text), open) = try timed { try library.document(name: large.name) }
      let edited = text + "\nEdited during the performance run.\n"
      let save = try timed { try library.edit(name: large.name, baseline: baseline, text: edited) }
        .1
      originals[large.name] = edited
      Report.record(
        "Open large SKILL.md for editing", area: "Library", profile: profile.name, value: open,
        goal: .atMost(100, .value), note: "\(text.utf8.count / 1024) KB")
      Report.record(
        "Save large SKILL.md", area: "Library", profile: profile.name, value: save,
        note: "\(edited.utf8.count / 1024) KB, with a new revision")
    }

    // Export a backup, then restore it into another workspace's empty library.
    let base = home.deletingLastPathComponent()
    let exports = base.appendingPathComponent("exports")
    let other = base.appendingPathComponent("restored-workspace")
    for folder in [exports, other] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    let (backup, exported) = try timed { try library.backup(to: exports) }
    let copy = try Library(home: other)
    let restored = try timed {
      try copy.restoreBackup(from: exports.appendingPathComponent(backup))
    }.1
    Report.record(
      "Export library backup", area: "Library", profile: profile.name, value: exported,
      note: "\(originals.count) skills")
    Report.record(
      "Restore library backup", area: "Library", profile: profile.name, value: restored,
      note: "Into an empty library in another workspace")

    // No data loss: every skill reads back exactly as imported or saved, in the
    // library and in the restored backup.
    var lost: [String] = []
    for (name, text) in originals.sorted(by: { $0.key < $1.key }) {
      if (try? library.document(name: name).1) != text { lost.append(name) }
      if (try? copy.document(name: name).1) != text { lost.append(name + " (backup)") }
    }
    Report.record(
      "Skills changed or lost", area: "Data safety", profile: profile.name, unit: "count",
      value: Double(lost.count), goal: .atMost(0, .value),
      note: "\(originals.count) skills compared byte for byte, in the library and its backup"
        + (lost.isEmpty ? "" : "; first: " + lost.prefix(3).joined(separator: ", ")))
    #expect(lost.isEmpty)
  }
}
