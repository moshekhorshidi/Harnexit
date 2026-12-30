import CryptoKit
import Darwin
import Foundation
import SkillInventory

public struct Asset: Codable, Identifiable, Sendable {
  public var id: UUID
  public var name: String
  public var revisions: [String]
  public var revisionNames: [String: String]?
  public var savedAt: [String: Date]?
  public var summary: String?
  public var modifiedAt: Date?
  public var archived: Bool?
  public var current: String
}
public struct LibraryState: Codable, Sendable {
  public var version = 1
  public var assets: [Asset] = []
  public var deployments: [String: String] = [:]
  public var ownedCopies: Set<String>?
  public var profiles: [String: [UUID]] = [:]
  public var trash: [TrashedSkill]?
  public var serverTrash: [TrashedServer]?
  public var trashCount: Int { (trash?.count ?? 0) + (serverTrash?.count ?? 0) }

  /// Revisions that pruning `item` would delete: all except its current revision
  /// and any revision that is installed in a harness.
  public func prunableRevisions(of item: Asset) -> [String] {
    let needed = Set(deployments.values).union([item.current])
    return item.revisions.filter { !needed.contains($0) }
  }
}

/// A library entry the user removed. Its revisions stay in the vault until the
/// entry is deleted permanently, so restoring it brings back the whole history.
public struct TrashedSkill: Codable, Identifiable, Sendable {
  public var asset: Asset
  public var removedAt: Date
  public var profiles: [String]
  public var deployments: [String: String]
  public var ownedCopies: [String]
  public var id: UUID { asset.id }
}
public struct TrashedServer: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public let name: String
  public let path: String
  public let removedAt: Date
  fileprivate let backup: String
  fileprivate let checksum: Data
}

public struct Plan: Sendable {
  public let name: String
  public let harness: Harness
  public let digest: String
  public let previous: String?
  public let root: SkillRoot
  public let path: String
  public let notice: String?
  public let overlapWarning: String?
  public let files: [String]
  public let changes: [String]
  public let textChanges: [String: String]
  public let bytes: Int
  public let deploying: Bool
  public var summary: String? = nil
  public internal(set) var allowNewRoot = false
}

private struct Transaction: Codable {
  var harness: Harness
  var name: String
  var removal: Bool?
  var physicalRoot: SkillRoot?
  var stage: String
  var old: String?
  var new: String
  var cleanupDigest: String?
}

public final class Library {
  private let workspace: URL
  private let home: Directory
  private let vault: Directory
  private let objects: Directory
  private let inProcess = NSLock()
  private let readOnly: Bool
  private let lock: Int32
  private let encoder = JSONEncoder()

  public convenience init(home url: URL) throws { try self.init(home: url, readOnly: false) }
  private init(home url: URL, readOnly: Bool) throws {
    workspace = url
    self.readOnly = readOnly
    home = try Directory(home: url)
    vault = try Self.vault(in: home, create: !readOnly)
    objects = try vault.child("revisions", create: !readOnly)
    lock = openat(
      vault.fd, "lock",
      (readOnly ? O_RDONLY : O_RDWR | O_CREAT) | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
    try check(lock >= 0, "Open library lock")
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
  }
  deinit { close(lock) }

  static func vaultName(in home: Directory) throws -> String {
    let names = try [".harnexit", ".harnex", ".harness-hub"].filter { try home.info($0) != nil }
    guard names.count <= 1 else {
      throw HubError(
        "Multiple vaults found (" + names.joined(separator: ", ")
          + "). Back up and move all but one outside this workspace.")
    }
    return names.first ?? ".harnexit"
  }

  static func vault(in home: Directory, create: Bool) throws -> Directory {
    let vault = try home.child(vaultName(in: home), create: create)
    // Cover every creation path, including backup copies saved before the library opens.
    if create, try vault.info(".gitignore") == nil {
      try vault.writeNew(".gitignore", Data("*\n".utf8))
      try vault.flush()
    }
    return vault
  }

  private func locked<T>(_ action: (inout LibraryState) throws -> T) throws -> T {
    guard inProcess.try() else { throw HubError("Library is busy.") }
    defer { inProcess.unlock() }
    try check(flock(lock, LOCK_EX | LOCK_NB) == 0, "Library is busy")
    defer { flock(lock, LOCK_UN) }
    var state = LibraryState()
    if try vault.info("library.json") != nil {
      state = try JSONDecoder().decode(
        LibraryState.self, from: vault.readFile("library.json", limit: 8_388_608).0)
      guard state.version == 1 else { throw HubError("Unsupported vault version.") }
    }
    if readOnly {
      if try vault.info("pending.json") != nil || vault.info("rename.json") != nil {
        throw HubError("An interrupted transaction needs recovery in the desktop app.")
      }
    } else {
      try recoverRename(state)
      try recover(&state)
    }
    return try action(&state)
  }
  private func save(_ state: LibraryState) throws {
    let data = try encoder.encode(state)
    guard data.count <= 8_388_608 else {
      throw HubError("Library metadata reached its size limit.")
    }
    try vault.atomic("library.json", data)
  }

  private static func validate(_ name: String) throws {
    try component(name)
    guard !name.hasPrefix(".") else { throw HubError("Hidden skill names cannot be managed.") }
  }
  private func revision(_ digest: String) throws -> BundleData {
    guard digest.count == 64, digest.allSatisfy({ "0123456789abcdef".contains($0) }) else {
      throw HubError("Invalid revision.")
    }
    let result = try BundleData(objects.child(digest))
    guard result.digest == digest else {
      throw HubError("Stored revision failed integrity verification.")
    }
    return result
  }
  private func remember(_ bundle: BundleData) throws {
    let digest = bundle.digest
    if try objects.info(digest) != nil {
      _ = try revision(digest)
      return
    }
    let stage = ".hub-" + UUID().uuidString
    try bundle.materialize(in: objects.child(stage, create: true))
    try check(
      renameatx_np(objects.fd, stage, objects.fd, digest, UInt32(RENAME_EXCL)) == 0,
      "Store revision")
    try objects.flush()
  }
  private struct Destination {
    let root: SkillRoot
    var notice: String? = nil
    var warning: String? = nil
  }

  private func destination(_ name: String, _ harness: Harness, allowNewRoot: Bool) throws
    -> Destination
  {
    let rows = try discover(home: home)
    let writeRoot: SkillRoot = harness == .cursor ? .shared : harness.roots(in: home)[0]
    let readers = rows.filter { $0.roots.contains(writeRoot) }
    if let issue = readers.flatMap(\.issues).first {
      throw HubError("Cannot verify skill visibility at " + issue.path + ". " + issue.message)
    }
    let matches = Set(
      readers.flatMap(\.skills).filter { $0.name.caseInsensitiveCompare(name) == .orderedSame })
    let paths = matches.map(\.id).sorted().joined(separator: ", ")
    let visible = Set(rows.filter { $0.harness == harness }.flatMap(\.skills)).intersection(matches)
    guard visible.count <= 1, matches.allSatisfy({ $0.name == name }) else {
      throw HubError("Overlapping skill names. Review the existing copies at " + paths)
    }
    if let existing = visible.first,
      existing.linked || existing.path != name
        || (existing.root != writeRoot && !(harness == .cursor && existing.root == .cursor))
    {
      return Destination(
        root: existing.root,
        notice: "Already visible through " + existing.id
          + ". Manage the original location to change its contents.")
    }
    let root = visible.first?.root ?? writeRoot
    if !allowNewRoot, root != .shared, try baseDirectory(home, root) == nil {
      throw HubError("The selected harness directory is absent.")
    }
    let others = matches.subtracting(visible)
    guard !others.isEmpty else { return Destination(root: root) }
    let counterpart: SkillRoot = harness == .claude ? .shared : .claude
    guard harness == .codex || harness == .claude, others.count == 1,
      let other = others.first, other.root == counterpart, other.path == name, !other.linked
    else { throw HubError("Overlapping skill names. Review the existing copies at " + paths) }
    let affected = readers.filter { $0.roots.contains(other.root) }
      .map { $0.harness.rawValue }.joined(separator: ", ")
    return Destination(
      root: root,
      warning:
        "Some tools will see two copies of this skill. \(harness.rawValue) uses \(root.rawValue)/skills/\(name). The copy at \(other.id) stays unchanged. \(affected) can read both locations. Later edits may make the versions differ."
    )
  }
  private func snapshot(_ dir: Directory?, _ name: String) throws -> BundleData? {
    guard let dir, try dir.info(name) != nil else { return nil }
    return try BundleData(dir.child(name))
  }
  private func key(_ root: SkillRoot, _ name: String) -> String { root.rawValue + "/" + name }
  private func asset(_ state: LibraryState, _ name: String) throws -> Asset? {
    let found = state.assets.first {
      $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        == name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
    if let found, found.name != name {
      throw HubError("A similarly named skill is already in your library.")
    }
    return found
  }

  public static func reviewSync(home: URL, name: String, harness: Harness) throws -> Plan {
    try Library(home: home, readOnly: true).preview(name: name, harness: harness, deploy: true)
  }

  public func state() throws -> LibraryState { try locked { $0 } }
  public func preview(
    name: String, harness: Harness, deploy: Bool, source: SkillRoot? = nil,
    allowNewRoot: Bool = false
  ) throws
    -> Plan
  {
    try Self.validate(name)
    return try locked { state in
      let known = try asset(state, name)
      let physical: SkillRoot
      var warning: String?
      if deploy {
        let choice = try destination(name, harness, allowNewRoot: allowNewRoot)
        physical = choice.root
        warning = choice.warning
        if let notice = choice.notice {
          guard let known else { throw HubError("Import the skill first.") }
          return Plan(
            name: name, harness: harness, digest: known.current, previous: nil,
            root: physical, path: name, notice: notice, overlapWarning: nil, files: [], changes: [],
            textChanges: [:],
            bytes: 0, deploying: true, allowNewRoot: allowNewRoot)
        }
      } else {
        physical = source ?? harness.roots(in: home)[0]
        guard harness.roots(in: home).contains(physical) else {
          throw HubError("Unsupported source directory.")
        }
      }
      let target = try snapshot(skillDirectory(home, physical), name)
      let bundle: BundleData
      if deploy {
        guard let known else { throw HubError("Import this skill into your library first.") }
        bundle = try revision(known.current)
        if let target,
          target.digest != bundle.digest && target.digest != state.deployments[key(physical, name)]
        {
          throw HubError(
            "Local changes detected. Review and import this harness copy before syncing.")
        }
      } else {
        guard let target else { throw HubError("The selected skill is missing.") }
        bundle = target.importable
      }
      try validateDocument(bundle.entries.first { $0.path == "SKILL.md" }?.data, name: name)
      let previousBundle = deploy ? target : try known.map { try revision($0.current) }
      let oldEntries = Dictionary(
        uniqueKeysWithValues: (previousBundle?.entries ?? []).map { ($0.path, $0) })
      let newEntries = Dictionary(uniqueKeysWithValues: bundle.entries.map { ($0.path, $0) })
      let changes = Set(oldEntries.keys).union(newEntries.keys).sorted().compactMap {
        path -> String? in
        switch (oldEntries[path], newEntries[path]) {
        case (nil, .some): return "Add   " + path
        case (.some, nil): return "Remove   " + path
        case (.some(let old), .some(let new))
        where old.data != new.data || old.executable != new.executable:
          return "Update   " + path
        default: return nil
        }
      }
      var textChanges = [String: String]()
      for path in ["SKILL.md"]
        + Set(oldEntries.keys).union(newEntries.keys).subtracting(["SKILL.md"]).sorted()
      where textChanges.count < 12 {
        if oldEntries[path] == nil, let data = newEntries[path]?.data, !data.contains(0) {
          textChanges[path] =
            revealingHidden(String(decoding: data.prefix(24576), as: UTF8.self))
            + (data.count > 24576 ? "… (truncated)" : "")
          continue
        }
        textChanges[path] = textPreview(
          before: oldEntries[path]?.data, after: newEntries[path]?.data)
      }
      return Plan(
        name: name, harness: harness, digest: bundle.digest,
        previous: deploy ? target?.digest : known?.current,
        root: physical, path: name, notice: nil, overlapWarning: warning,
        files: bundle.entries.filter { $0.data != nil }.map(\.path),
        changes: changes + bundle.entries.filter(\.executable).map { "Executable   " + $0.path },
        textChanges: textChanges,
        bytes: bundle.entries.reduce(0) { $0 + ($1.data?.count ?? 0) }, deploying: deploy,
        summary: bundle.entries.first { $0.path == "SKILL.md" }?.data.flatMap {
          skillSummary(String(decoding: $0, as: UTF8.self))
        }, allowNewRoot: allowNewRoot)
    }
  }

  public func apply(_ plan: Plan, confirmOverlap: Bool = false) throws {
    try Self.validate(plan.name)
    try locked { state in
      if plan.deploying {
        let choice = try destination(plan.name, plan.harness, allowNewRoot: plan.allowNewRoot)
        guard choice.root == plan.root, choice.notice == plan.notice,
          choice.warning == plan.overlapWarning
        else {
          throw HubError("Visibility changed. Review again.")
        }
        if choice.notice != nil { return }
        if choice.warning != nil && !confirmOverlap {
          throw HubError("Confirm the reviewed overlapping copies before applying.")
        }
      }
      let target = try snapshot(skillDirectory(home, plan.root), plan.name)
      let known = try asset(state, plan.name)
      let id = key(plan.root, plan.name)
      if !plan.deploying {
        guard let source = target, case let target = source.importable,
          target.digest == plan.digest,
          known?.current == plan.previous
        else {
          throw HubError("Import preview is stale. Review again.")
        }
        try remember(target)
        update(&state, name: plan.name, bundle: target)
        state.deployments[id] = source.digest
        try save(state)
        return
      }
      guard known?.current == plan.digest, target?.digest == plan.previous else {
        throw HubError("Sync preview is stale. Review again.")
      }
      if target?.digest == plan.digest {
        state.deployments[id] = plan.digest
        try save(state)
        return
      }
      guard target == nil || target?.digest == state.deployments[id] else {
        throw HubError("This copy has independent changes.")
      }
      let content = try revision(plan.digest)
      guard let dir = try skillDirectory(home, plan.root, create: true) else {
        throw HubError("Harness directory disappeared.")
      }
      let txn = Transaction(
        harness: plan.harness, name: plan.name, physicalRoot: plan.root,
        stage: ".hub-" + UUID().uuidString, old: plan.previous, new: plan.digest)
      guard let staging = try baseDirectory(home, plan.root) else {
        throw HubError("Destination disappeared.")
      }
      // Record this exact stage before the first write. Never infer ownership from a filename.
      guard try staging.info(txn.stage) == nil else {
        throw HubError("Staging path already exists.")
      }
      try recordCleanup(txn, digest: txn.new)
      try content.materialize(in: staging.child(txn.stage, create: true))
      try vault.atomic("pending.json", encoder.encode(txn))
      // Atomic directory switch. The previous bundle stays in the stage until verified.
      let flags = target == nil ? RENAME_EXCL : RENAME_SWAP
      try check(
        renameatx_np(staging.fd, txn.stage, dir.fd, plan.name, UInt32(flags)) == 0,
        "Activate reviewed copy")
      try staging.flush()
      try dir.flush()
      try recover(&state)
    }
  }

  private func removeStage(_ parent: Directory, _ name: String) throws {
    let stage = try parent.child(name)
    let bundle = try BundleData(stage)
    for entry in bundle.entries.reversed() {
      let parts = entry.path.split(separator: "/").map(String.init)
      var dir = stage
      for part in parts.dropLast() { dir = try dir.child(part) }
      try check(
        unlinkat(dir.fd, parts.last!, entry.data == nil ? AT_REMOVEDIR : 0) == 0,
        "Clear staged entry")
    }
    try check(unlinkat(parent.fd, name, AT_REMOVEDIR) == 0, "Clear staged directory")
  }
  private func recover(_ state: inout LibraryState) throws {
    guard try vault.info("pending.json") != nil else { return }
    let txn = try JSONDecoder().decode(
      Transaction.self, from: vault.readFile("pending.json", limit: 8192).0)
    try Self.validate(txn.name)
    // Legacy journals stored stages inside the live directory.
    let physical = txn.physicalRoot ?? (txn.harness.readRoots[0])
    guard txn.harness.readRoots.contains(physical), txn.stage.hasPrefix(".hub-"),
      UUID(uuidString: String(txn.stage.dropFirst(5))) != nil
    else {
      throw HubError(
        "Cannot recover pending operation. Keep the vault and harness copies for review.")
    }
    if let digest = txn.cleanupDigest {
      guard digest == txn.new || digest == txn.old else {
        throw HubError("Invalid staging record.")
      }
      // The swap is settled, so a folder deleted since then has nothing left to clear.
      if let staging = try? baseDirectory(home, physical),
        let stage = try? staging.child(txn.stage), let entries = try? revision(digest).entries
      {
        let files = Dictionary(
          entries.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        if (try? holds(stage, in: files)) == true { try? removeTree(staging, txn.stage) }
      }
      try completeTransaction()
      return
    }
    guard let dir = try skillDirectory(home, physical),
      let staging = txn.physicalRoot == nil ? dir : try baseDirectory(home, physical)
    else {
      throw HubError(
        "Cannot recover pending operation. Keep the vault and harness copies for review.")
    }
    let live = try snapshot(dir, txn.name)?.digest
    let staged = try snapshot(staging, txn.stage)?.digest
    if txn.removal == true {
      if live == nil && staged == txn.old {
        let id = key(physical, txn.name)
        state.ownedCopies?.remove(id)
        state.deployments.removeValue(forKey: id)
        try save(state)
      } else if live != txn.old || staged != nil {
        throw HubError("Removal interrupted by independent changes. Retain both copies for review.")
      }
    } else if live == txn.new && (staged == txn.old || staged == nil) {
      let id = key(physical, txn.name)
      state.deployments[id] = txn.new
      // Updating an imported user original does not confer uninstall ownership.
      if txn.old == nil { state.ownedCopies = (state.ownedCopies ?? []).union([id]) }
      try save(state)
    } else if live != txn.old || staged != txn.new {
      throw HubError("A file changed during sync. Both copies were retained for manual review.")
    }
    // The state is durable. A kill during cleanup must never replay the swap.
    if let staged {
      try recordCleanup(txn, digest: staged)
      try removeStage(staging, txn.stage)
    }
    try completeTransaction()
  }
  private func recordCleanup(_ txn: Transaction, digest: String) throws {
    var record = txn
    record.cleanupDigest = digest
    try vault.atomic("pending.json", encoder.encode(record))
  }
  private func completeTransaction() throws {
    try check(unlinkat(vault.fd, "pending.json", 0) == 0, "Complete transaction")
    try vault.flush()
  }
  private func update(_ state: inout LibraryState, name: String, bundle: BundleData) {
    let digest = bundle.digest
    let summary = bundle.entries.first { $0.path == "SKILL.md" }?.data.flatMap {
      skillSummary(String(decoding: $0, as: UTF8.self))
    }
    if let i = state.assets.firstIndex(where: { $0.name == name }) {
      if !state.assets[i].revisions.contains(digest) { state.assets[i].revisions.append(digest) }
      var dates = state.assets[i].savedAt ?? [:]
      if dates[digest] == nil { dates[digest] = Date() }
      state.assets[i].savedAt = dates
      state.assets[i].revisionNames?[digest] = name
      state.assets[i].summary = summary
      if state.assets[i].current != digest { state.assets[i].modifiedAt = Date() }
      state.assets[i].current = digest
    } else {
      state.assets.append(
        Asset(
          id: UUID(), name: name, revisions: [digest], savedAt: [digest: Date()], summary: summary,
          modifiedAt: Date(), current: digest))
    }
  }

  public func archive(_ item: Asset, archived: Bool) throws {
    try locked { state in
      guard let index = state.assets.firstIndex(where: { $0.id == item.id }) else {
        throw HubError("Skill no longer available.")
      }
      state.assets[index].archived = archived
      try save(state)
    }
  }
  public func previewDocument(_ item: Asset, digest: String) throws -> String {
    try locked { state in
      guard state.assets.contains(where: { $0.id == item.id && $0.revisions.contains(digest) }),
        let data = try revision(digest).entries.first(where: { $0.path == "SKILL.md" })?.data,
        let text = String(data: data, encoding: .utf8)
      else { throw HubError("Revision unavailable.") }
      return text
    }
  }
  public func document(name: String) throws -> (String, String) {
    try locked { state in
      guard let known = try asset(state, name),
        let data = try revision(known.current).entries.first(where: { $0.path == "SKILL.md" })?
          .data,
        let text = String(data: data, encoding: .utf8)
      else { throw HubError("A UTF-8 SKILL.md is required for editing.") }
      return (known.current, text)
    }
  }
  public func renameSkill(_ asset: Asset, to name: String) throws {
    let (baseline, text) = try document(name: asset.name)
    guard asset.current == baseline else { throw HubError("Refresh before renaming this skill.") }
    let data = try renamedDocument(Data(text.utf8), from: asset.name, to: name)
    try edit(name: asset.name, baseline: baseline, text: String(decoding: data, as: UTF8.self))
  }

  private struct Move: Codable {
    let root: SkillRoot
    let before: String
    let after: String
    let token: UUID
    var stage: String { ".hub-" + token.uuidString }
  }
  private struct RenameJournal: Codable {
    let id: UUID
    let source: String
    let target: String
    var moves: [Move] = []
  }

  // Keep installed versions independent of library edits. Only the YAML name travels
  // with the folder. The library manifest is the commit point for all roots.
  private func saveRename(_ state: inout LibraryState, from source: String, to target: String)
    throws
  {
    guard source != target else { return try save(state) }
    try Self.validate(source)
    guard let asset = state.assets.first(where: { $0.name == target }) else {
      throw HubError("Skill unavailable.")
    }
    for row in try discover(home: home) {
      for location in row.skills {
        if location.name.caseInsensitiveCompare(target) == .orderedSame
          || (location.name.caseInsensitiveCompare(source) == .orderedSame
            && (location.path != source || location.linked))
        {
          throw HubError("Resolve the overlapping skill at " + location.id + " before renaming.")
        }
      }
    }
    var journal = RenameJournal(id: asset.id, source: source, target: target)
    for root in SkillRoot.allCases {
      let old = key(root, source)
      let new = key(root, target)
      let dir = try skillDirectory(home, root)
      guard try dir?.info(target) == nil else {
        throw HubError("A folder already exists at \(root.rawValue)/skills/\(target).")
      }
      let expected = state.deployments.removeValue(forKey: old)
      let owned = state.ownedCopies?.remove(old) != nil
      state.deployments.removeValue(forKey: new)
      state.ownedCopies?.remove(new)
      guard var bundle = try snapshot(dir, source) else { continue }
      guard bundle.digest == expected,
        let i = bundle.entries.firstIndex(where: { $0.path == "SKILL.md" }),
        let data = bundle.entries[i].data
      else {
        throw HubError(
          "Review or import the untracked or changed copy at \(root.rawValue)/skills/\(source) before renaming."
        )
      }
      let before = bundle.digest
      let updated = try renamedDocument(data, from: source, to: target)
      bundle.entries[i] = Entry(
        path: "SKILL.md", data: updated, executable: bundle.entries[i].executable)
      guard updated.count <= 4_194_304,
        bundle.entries.reduce(0, { $0 + ($1.data?.count ?? 0) }) <= BundleData.byteLimit
      else {
        throw HubError("Renamed copy exceeds the bundle size limit.")
      }
      let move = Move(root: root, before: before, after: bundle.digest, token: UUID())
      journal.moves.append(move)
      state.deployments[new] = move.after
      if owned { state.ownedCopies = (state.ownedCopies ?? []).union([new]) }
    }
    guard !journal.moves.isEmpty else { return try save(state) }
    try vault.atomic("rename.json", encoder.encode(journal))
    do {
      for move in journal.moves {
        guard let dir = try skillDirectory(home, move.root),
          let base = try baseDirectory(home, move.root),
          try snapshot(dir, source)?.digest == move.before
        else { throw HubError("Installed skill changed during rename.") }
        let folder = try dir.child(source)
        let (data, _) = try folder.readFile("SKILL.md", limit: 4_194_304)
        let updated = try renamedDocument(data, from: source, to: target)
        guard let info = try folder.info("SKILL.md") else { throw HubError("Missing SKILL.md.") }
        let mode = info.st_mode & 0o777
        try base.writeNew(move.stage, updated, mode: mode)
        try base.flush()
        try check(
          renameatx_np(dir.fd, source, dir.fd, target, UInt32(RENAME_EXCL)) == 0,
          "Rename skill folder")
        try dir.flush()
        try check(
          renameatx_np(base.fd, move.stage, folder.fd, "SKILL.md", UInt32(RENAME_SWAP)) == 0,
          "Rename skill header")
        try folder.flush()
        try base.flush()
        guard try snapshot(dir, target)?.digest == move.after,
          try base.readFile(move.stage, limit: 4_194_304).0 == data
        else {
          throw HubError("Installed copy changed during rename.")
        }
      }
      try save(state)
    } catch {
      // Reload the on-disk commit point even if flushing the manifest failed.
      let saved = try JSONDecoder().decode(
        LibraryState.self, from: vault.readFile("library.json", limit: 8_388_608).0)
      try recoverRename(saved)
      throw error
    }
    try recoverRename(state)
  }

  private func recoverRename(_ state: LibraryState) throws {
    guard try vault.info("rename.json") != nil else { return }
    let journal = try JSONDecoder().decode(
      RenameJournal.self, from: vault.readFile("rename.json", limit: 16384).0)
    let source = journal.source
    let target = journal.target
    try Self.validate(source)
    try Self.validate(target)
    let problem = HubError(
      "A copy changed during rename. Keep the workspace and staging files for review.")
    guard let asset = state.assets.first(where: { $0.id == journal.id }),
      source != target, asset.name == source || asset.name == target
    else { throw problem }
    let committed = asset.name == target
    for move in journal.moves.reversed() {
      guard state.deployments[key(move.root, asset.name)] == (committed ? move.after : move.before),
        let dir = try skillDirectory(home, move.root), let base = try baseDirectory(home, move.root)
      else { throw problem }
      let staged = try base.info(move.stage) != nil
      if !committed, staged, try dir.info(source) == nil {
        guard var live = try snapshot(dir, target) else { throw problem }
        if live.digest == move.after {
          let folder = try dir.child(target)
          let (original, executable) = try base.readFile(move.stage, limit: 4_194_304)
          guard let i = live.entries.firstIndex(where: { $0.path == "SKILL.md" }) else {
            throw problem
          }
          live.entries[i] = Entry(path: "SKILL.md", data: original, executable: executable)
          guard live.digest == move.before else { throw problem }
          try check(
            renameatx_np(base.fd, move.stage, folder.fd, "SKILL.md", UInt32(RENAME_SWAP)) == 0,
            "Restore skill header")
          try folder.flush()
          try base.flush()
        }
        guard live.digest == move.before else { throw problem }
        try check(
          renameatx_np(dir.fd, target, dir.fd, source, UInt32(RENAME_EXCL)) == 0,
          "Restore skill folder")
        try dir.flush()
      }
      if staged {
        let folder = try dir.child(asset.name)
        let current = try folder.readFile("SKILL.md", limit: 4_194_304).0
        let backup = try base.readFile(move.stage, limit: 4_194_304).0
        let renamed = try renamedDocument(committed ? backup : current, from: source, to: target)
        // A failed write can leave a partial temporary file before any move.
        guard committed ? renamed == current : renamed.starts(with: backup) else { throw problem }
        try check(unlinkat(base.fd, move.stage, 0) == 0, "Clear rename stage")
        try base.flush()
      }
    }
    try check(unlinkat(vault.fd, "rename.json", 0) == 0, "Complete rename")
    try vault.flush()
  }

  private func rename(_ state: inout LibraryState, from name: String, to target: String) throws {
    guard name != target else { return }
    try Self.validate(target)
    let conflicts: (Asset) -> Bool = {
      $0.name.compare(target, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }
    guard let i = state.assets.firstIndex(where: { $0.name == name }),
      !state.assets.contains(where: { $0.name != name && conflicts($0) }),
      !(state.trash ?? []).contains(where: { conflicts($0.asset) })
    else { throw HubError("A skill with this name already exists in the library or Trash.") }
    // Older libraries have no per-revision names. Record them before changing the asset.
    var names = state.assets[i].revisionNames ?? [:]
    for digest in state.assets[i].revisions where names[digest] == nil { names[digest] = name }
    state.assets[i].revisionNames = names
    state.assets[i].name = target
  }

  @discardableResult
  public func edit(name: String, baseline: String, text: String) throws -> String {
    try locked { state in
      guard try asset(state, name)?.current == baseline else {
        throw HubError("The skill changed. Reopen the editor.")
      }
      var bundle = try revision(baseline)
      let data = Data(text.utf8)
      guard data.count <= 4_194_304,
        let i = bundle.entries.firstIndex(where: { $0.path == "SKILL.md" })
      else { throw HubError("Invalid skill document.") }
      let target = try validateDocument(data)
      try rename(&state, from: name, to: target)
      bundle.entries[i] = Entry(
        path: "SKILL.md", data: data, executable: bundle.entries[i].executable)
      guard bundle.entries.reduce(0, { $0 + ($1.data?.count ?? 0) }) <= BundleData.byteLimit else {
        throw HubError("Bundle exceeds size limit.")
      }
      try remember(bundle)
      update(&state, name: target, bundle: bundle)
      try saveRename(&state, from: name, to: target)
      return target
    }
  }
  public func restore(name: String, baseline: String, to digest: String) throws {
    try locked { state in
      guard let existing = try asset(state, name), existing.current == baseline,
        existing.revisions.contains(digest)
      else { throw HubError("Refresh before restoring this revision.") }
      let target = existing.revisionNames?[digest] ?? name
      try rename(&state, from: name, to: target)
      update(&state, name: target, bundle: try revision(digest))
      try saveRename(&state, from: name, to: target)
    }
  }
  public func removeCopy(name: String, root: SkillRoot, expected: String) throws {
    try Self.validate(name)
    try locked { state in
      let id = key(root, name)
      guard state.ownedCopies?.contains(id) == true, state.deployments[id] == expected,
        let dir = try skillDirectory(home, root), let bundle = try snapshot(dir, name),
        bundle.digest == expected
      else { throw HubError("Removal requires the unchanged copy created by this app.") }
      try remember(bundle)
      guard let parent = try baseDirectory(home, root) else {
        throw HubError("Missing installation.")
      }
      guard
        let harness = (Harness.allCases + [.gemini, .antigravityIDE]).first(where: { $0.owns(root) }
        )
      else {
        throw HubError("Unknown managed root.")
      }
      let txn = Transaction(
        harness: harness, name: name, removal: true, physicalRoot: root,
        stage: ".hub-" + UUID().uuidString, old: expected, new: expected)
      try vault.atomic("pending.json", encoder.encode(txn))
      try check(
        renameatx_np(dir.fd, name, parent.fd, txn.stage, UInt32(RENAME_EXCL)) == 0,
        "Retire installed copy")
      try parent.flush()
      try dir.flush()
      try recover(&state)
    }
  }

  /// Moves a library entry to Trash with its profile memberships and installation
  /// records. Installed copies stay on disk and no revision is deleted.
  public func moveToTrash(_ item: Asset) throws {
    try locked { state in
      guard let current = state.assets.first(where: { $0.id == item.id }),
        current.current == item.current,
        current.revisions == item.revisions
      else { throw HubError("Refresh before removing this library entry.") }
      var entry = TrashedSkill(
        asset: current, removedAt: Date(), profiles: [], deployments: [:], ownedCopies: [])
      state.assets.removeAll { $0.id == item.id }
      for profile in state.profiles.keys.sorted()
      where state.profiles[profile]?.contains(item.id) == true {
        entry.profiles.append(profile)
        state.profiles[profile]?.removeAll { $0 == item.id }
        if state.profiles[profile]?.isEmpty == true { state.profiles.removeValue(forKey: profile) }
      }
      for root in SkillRoot.allCases {
        let id = key(root, current.name)
        if let digest = state.deployments.removeValue(forKey: id) { entry.deployments[id] = digest }
        if state.ownedCopies?.remove(id) != nil { entry.ownedCopies.append(id) }
      }
      state.trash = (state.trash ?? []) + [entry]
      try save(state)
    }
  }

  /// Puts a trashed entry back with its history, profiles and installation records.
  public func restoreFromTrash(_ id: UUID) throws {
    try locked { state in
      guard let entry = state.trash?.first(where: { $0.id == id }) else {
        throw HubError("This skill is no longer in Trash. Refresh and try again.")
      }
      let folded = { (name: String) in
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
      }
      if let clash = state.assets.first(where: {
        $0.id == id || folded($0.name) == folded(entry.asset.name)
      }) {
        throw HubError(
          "Your library already has a skill named " + clash.name
            + ". Move that one to Trash first, then restore this one.")
      }
      _ = try revision(entry.asset.current)
      state.trash?.removeAll { $0.id == id }
      if state.trash?.isEmpty == true { state.trash = nil }
      state.assets.append(entry.asset)
      for profile in entry.profiles {
        var members = state.profiles[profile] ?? []
        if !members.contains(id) { members.append(id) }
        state.profiles[profile] = members
      }
      for (record, digest) in entry.deployments where state.deployments[record] == nil {
        state.deployments[record] = digest
        if entry.ownedCopies.contains(record) {
          state.ownedCopies = (state.ownedCopies ?? []).union([record])
        }
      }
      try save(state)
    }
  }

  /// Deletes one trashed entry and the revisions nothing else uses. Cannot be undone.
  public func deleteFromTrash(_ id: UUID) throws {
    try locked { state in
      guard state.trash?.contains(where: { $0.id == id }) == true else {
        throw HubError("This skill is no longer in Trash. Refresh and try again.")
      }
      state.trash?.removeAll { $0.id == id }
      if state.trash?.isEmpty == true { state.trash = nil }
      try save(state)
      collect(state)
    }
  }

  // Keep only a reference to the editor's private backup, never credentials in library.json.
  public func trashServer(_ file: ServerFile, name: String) throws {
    try locked { state in
      guard file.entries[name] != nil, !file.manual else {
        throw HubError("Review this server in the file editor.")
      }
      let text = try file.changing(name, to: nil)
      guard
        let backup = try ContextShare.save(
          home: workspace, path: file.id, before: file.original, text: text)
      else {
        throw HubError("No server backup was created.")
      }
      let item = TrashedServer(
        id: UUID(), name: name, path: file.id, removedAt: Date(), backup: backup,
        checksum: Data(SHA256.hash(data: Data(file.original.utf8))))
      state.serverTrash = (state.serverTrash ?? []) + [item]
      do { try save(state) } catch {
        try ContextShare.save(home: workspace, path: file.id, before: text, text: file.original)
        throw error
      }
    }
  }

  public func manageServerTrash(_ item: TrashedServer, restore: Bool) throws {
    try locked { state in
      guard state.serverTrash?.contains(item) == true else {
        throw HubError("Refresh Trash and try again.")
      }
      if restore {
        let prefix = try Self.vaultName(in: home) + "/replaced/"
        guard item.backup.hasPrefix(prefix), !item.backup.dropFirst(prefix.count).contains("/"),
          let target = ServerFile.knownPaths[item.path],
          let current = try ContextShare.read(home: workspace, path: item.path),
          let original = try ContextShare.read(home: workspace, path: item.backup),
          Data(SHA256.hash(data: Data(original.utf8))) == item.checksum
        else { throw HubError("The original configuration or its backup is missing or changed.") }
        let prior = ServerFile(target: target, path: item.path, text: original)
        guard prior.entries[item.name] != nil else {
          throw HubError("The backup doesn't contain this server.")
        }
        let matches = try [false, true].contains { sortingAll in
          try prior.changing(item.name, to: nil, sortingAll: sortingAll).utf8.elementsEqual(
            current.utf8)
        }
        guard matches else {
          throw HubError(
            "The configuration changed. Restore newer removals first or review the backup at "
              + item.backup)
        }
        try ContextShare.save(home: workspace, path: item.path, before: current, text: original)
      }
      state.serverTrash?.removeAll { $0.id == item.id }
      if state.serverTrash?.isEmpty == true { state.serverTrash = nil }
      try save(state)
    }
  }

  /// Deletes every trashed entry the user reviewed. Cannot be undone.
  public func emptyTrash(expected: [UUID], servers: [TrashedServer] = []) throws {
    try locked { state in
      guard (state.trash ?? []).map(\.id) == expected, (state.serverTrash ?? []) == servers else {
        throw HubError("Trash changed. Review it again.")
      }
      state.trash = nil
      state.serverTrash = nil
      try save(state)
      collect(state)
    }
  }

  public func deleteProfile(_ name: String, expected: [UUID]) throws {
    try locked { state in
      guard state.profiles[name] == expected else {
        throw HubError("Profile changed. Refresh before deleting.")
      }
      state.profiles.removeValue(forKey: name)
      try save(state)
    }
  }
  public func prune(_ item: Asset) throws {
    try locked { state in
      guard let i = state.assets.firstIndex(where: { $0.id == item.id }),
        state.assets[i].current == item.current,
        state.assets[i].revisions == item.revisions
      else { throw HubError("History changed. Review again.") }
      let removed = Set(state.prunableRevisions(of: state.assets[i]))
      state.assets[i].revisionNames = state.assets[i].revisionNames?.filter {
        !removed.contains($0.key)
      }
      state.assets[i].revisions.removeAll { removed.contains($0) }
      state.assets[i].savedAt = state.assets[i].savedAt?.filter { !removed.contains($0.key) }
      try save(state)
      collect(state)
    }
  }
  /// Deletes revisions that no library entry, Trash entry or installed copy uses.
  /// Best effort: the new state is already saved, so a damaged or unreadable
  /// leftover is skipped rather than reported as a failed user operation.
  private func collect(_ state: LibraryState) {
    var retained = Set(state.assets.flatMap(\.revisions)).union(state.deployments.values)
    for entry in state.trash ?? [] {
      retained.formUnion(entry.asset.revisions)
      retained.formUnion(entry.deployments.values)
    }
    guard let names = try? objects.names(limit: 65_536) else { return }
    for name in names where !retained.contains(name) {
      // The lock is held, so a hidden stage here was left by an interrupted run.
      if name.hasPrefix(".hub-") || name.hasPrefix(".gc-") {
        try? removeTree(objects, name)
        continue
      }
      guard name.count == 64, name.allSatisfy({ "0123456789abcdef".contains($0) }) else {
        continue
      }
      // A crash while clearing this hidden directory cannot corrupt a revision.
      let stage = ".gc-" + UUID().uuidString
      guard renameatx_np(objects.fd, name, objects.fd, stage, UInt32(RENAME_EXCL)) == 0 else {
        continue
      }
      try? objects.flush()
      try? removeTree(objects, stage)
    }
  }
  /// Whether a possibly unfinished copy contains only folders and file contents from `files`.
  private func holds(_ dir: Directory, in files: [String: Entry], prefix: String = "") throws
    -> Bool
  {
    for name in try dir.names(limit: 512) {
      guard let expected = files[prefix + name], let type = try dir.info(name)?.st_mode else {
        return false
      }
      switch (type & S_IFMT, expected.data) {
      case (S_IFDIR, nil):
        guard try holds(dir.child(name), in: files, prefix: prefix + name + "/") else {
          return false
        }
      case (S_IFREG, .some(let data)):
        let (bytes, executable) = try dir.readFile(name, limit: data.count)
        guard executable == expected.executable, data.starts(with: bytes) else { return false }
      default: return false
      }
    }
    return true
  }
  /// Deletes a hidden vault directory, partial or damaged, without following links.
  private func removeTree(_ parent: Directory, _ name: String, depth: Int = 0) throws {
    guard depth < 16 else { throw HubError("Leftover directory is nested too deeply.") }
    let dir = try parent.child(name)
    for entry in try dir.names(limit: 4096) {
      if try dir.info(entry).map({ $0.st_mode & S_IFMT }) == S_IFDIR {
        try removeTree(dir, entry, depth: depth + 1)
      } else {
        try check(unlinkat(dir.fd, entry, 0) == 0, "Clear leftover entry")
      }
    }
    try check(unlinkat(parent.fd, name, AT_REMOVEDIR) == 0, "Clear leftover directory")
  }
  public func saveProfile(_ name: String, assets: [UUID], expected: [UUID]? = nil) throws {
    try component(name)
    try locked { state in
      guard state.profiles[name] == expected else {
        throw HubError("Profile changed. Review again.")
      }
      guard !assets.isEmpty, Set(assets).isSubset(of: Set(state.assets.map(\.id))) else {
        throw HubError("Choose at least one library skill.")
      }
      state.profiles[name] = assets
      try save(state)
    }
  }
}

extension Library {
  private static func checkedBackup(_ state: LibraryState) throws -> [String] {
    guard state.version == 1, Set(state.assets.map(\.id)).count == state.assets.count,
      Set(state.assets.map { $0.name.lowercased() }).count == state.assets.count
    else {
      throw HubError("Invalid backup manifest.")
    }
    var digests = Set<String>()
    for item in state.assets {
      try Self.validate(item.name)
      guard item.revisions.contains(item.current) else {
        throw HubError("Backup is missing a current revision.")
      }
      for digest in item.revisions {
        guard digest.utf8.count == 64, digest.allSatisfy({ "0123456789abcdef".contains($0) }) else {
          throw HubError("Invalid backup revision.")
        }
        digests.insert(digest)
      }
    }
    let ids = Set(state.assets.map(\.id))
    for (name, members) in state.profiles {
      try component(name)
      guard Set(members).isSubset(of: ids) else {
        throw HubError("A backup profile references a missing skill.")
      }
    }
    return digests.sorted()
  }
  /// Validate an export without installing its contents or changing the workspace.
  public static func verifyBackup(at source: URL) throws -> Int {
    let backup = try Directory(home: source)
    let state = try JSONDecoder().decode(
      LibraryState.self, from: backup.readFile("library.json", limit: 8_388_608).0)
    let revisions = try backup.child("revisions")
    for digest in try checkedBackup(state) {
      try Task.checkCancellation()
      guard try BundleData(revisions.child(digest)).digest == digest else {
        throw HubError("Backup integrity check failed.")
      }
    }
    return state.assets.count
  }
  public func backup(to destination: URL) throws -> String {
    try locked { state in
      let parent = try Directory(home: destination)
      let suffix = UUID().uuidString
      let name = "Harnexit Backup " + suffix
      let stage = ".hub-backup-" + suffix
      let backup = try parent.child(stage, create: true)
      var finished = false
      defer { if !finished { try? removeTree(parent, stage) } }
      let revisions = try backup.child("revisions", create: true)
      for digest in try Self.checkedBackup(state) {
        try revision(digest).materialize(in: revisions.child(digest, create: true))
      }
      var archived = state
      archived.deployments = [:]
      archived.ownedCopies = []
      // Backups hold the library and profiles. Trash is local and not exported.
      archived.trash = nil
      archived.serverTrash = nil
      try backup.atomic("library.json", encoder.encode(archived))
      try revisions.flush()
      try backup.flush()
      try check(
        renameatx_np(parent.fd, stage, parent.fd, name, UInt32(RENAME_EXCL)) == 0, "Finish backup")
      finished = true
      try parent.flush()
      return name
    }
  }

  public func restoreBackup(from source: URL) throws {
    try locked { state in
      guard state.assets.isEmpty, state.profiles.isEmpty else {
        throw HubError("Open a workspace with an empty library to restore an entire backup.")
      }
      let backup = try Directory(home: source)
      var archived = try JSONDecoder().decode(
        LibraryState.self, from: backup.readFile("library.json", limit: 8_388_608).0)
      let revisions = try backup.child("revisions")
      for digest in try Self.checkedBackup(archived) {
        let content = try BundleData(revisions.child(digest))
        guard content.digest == digest else { throw HubError("Backup integrity check failed.") }
        try remember(content)
      }
      archived.deployments = [:]
      archived.ownedCopies = []
      archived.trash = state.trash
      archived.serverTrash = state.serverTrash
      try save(archived)
    }
  }
}

extension Library {
  func addExternal(_ bundle: BundleData, name: String) throws {
    try Self.validate(name)
    try locked { state in
      guard try asset(state, name) == nil,
        !(state.trash ?? []).contains(where: { $0.asset.name == name })
      else { throw HubError("A skill with this name already exists in the library or Trash.") }
      try remember(bundle)
      update(&state, name: name, bundle: bundle)
      try save(state)
    }
  }
}
