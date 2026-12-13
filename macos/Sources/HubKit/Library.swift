import Foundation
import Darwin

public struct Asset: Codable, Identifiable {
    public var id: UUID
    public var name: String
    public var revisions: [String]
    public var current: String
}
public struct LibraryState: Codable {
    public var version = 1
    public var assets: [Asset] = []
    public var deployments: [String: String] = [:]
    public var profiles: [String: [UUID]] = [:]
}
public struct Plan {
    public let name: String
    public let harness: Harness
    public let digest: String
    public let previous: String?
    public let files: [String]
    public let changes: [String]
    public let bytes: Int
    public let deploying: Bool
}

private struct Transaction: Codable {
    var harness: Harness
    var name: String
    var stage: String
    var old: String?
    var new: String
}

public final class Library {
    private let home: Directory
    private let vault: Directory
    private let objects: Directory
    private let lock: Int32
    private let encoder = JSONEncoder()

    public init(home url: URL) throws {
        home = try Directory(home: url)
        vault = try home.child(".harness-hub", create: true)
        objects = try vault.child("revisions", create: true)
        lock = openat(vault.fd, "lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        try check(lock >= 0, "Open library lock")
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }
    deinit { close(lock) }

    private func locked<T>(_ action: (inout LibraryState) throws -> T) throws -> T {
        try check(flock(lock, LOCK_EX | LOCK_NB) == 0, "Library is busy")
        defer { flock(lock, LOCK_UN) }
        var state = LibraryState()
        if try vault.info("library.json") != nil {
            state = try JSONDecoder().decode(LibraryState.self, from: vault.readFile("library.json", limit: 8_388_608).0)
            guard state.version == 1 else { throw HubError("Unsupported vault version.") }
        }
        try recover(&state)
        return try action(&state)
    }
    private func save(_ state: LibraryState) throws {
        let data = try encoder.encode(state)
        guard data.count <= 8_388_608 else { throw HubError("Library metadata reached its size limit.") }
        try vault.atomic("library.json", data)
    }

    private func validate(_ name: String) throws {
        try component(name)
        guard !name.hasPrefix(".") else { throw HubError("Hidden skill names cannot be managed.") }
    }
    private func revision(_ digest: String) throws -> BundleData {
        guard digest.count == 64, digest.allSatisfy({ "0123456789abcdef".contains($0) }) else { throw HubError("Invalid revision.") }
        let result = try BundleData(objects.child(digest))
        guard result.digest == digest else { throw HubError("Stored revision failed integrity verification.") }
        return result
    }
    private func remember(_ bundle: BundleData) throws {
        let digest = bundle.digest
        if try objects.info(digest) != nil { _ = try revision(digest); return }
        let stage = ".hub-" + UUID().uuidString
        try bundle.materialize(in: objects.child(stage, create: true))
        try check(renameatx_np(objects.fd, stage, objects.fd, digest, UInt32(RENAME_EXCL)) == 0, "Store revision")
        try objects.flush()
    }
    /// The harness directory, or nil when it is absent. Every component must be a
    /// real directory, so a link cannot redirect writes outside the workspace.
    private func harnessDirectory(_ harness: Harness) throws -> Directory? {
        var dir = home
        for part in harness.components {
            guard let info = try dir.info(part) else { return nil }
            guard info.st_mode & S_IFMT == S_IFDIR else {
                throw HubError("\(harness.base) is a link or a file. Harness Hub only uses real directories.")
            }
            dir = try dir.child(part)
        }
        return dir
    }
    /// The harness skills directory. Only `skills` itself is ever created.
    private func root(_ harness: Harness, create: Bool = false) throws -> Directory? {
        guard let base = try harnessDirectory(harness) else { return nil }
        if !create, try base.info("skills") == nil { return nil }
        return try base.child("skills", create: create)
    }
    private func snapshot(_ dir: Directory?, _ name: String) throws -> BundleData? {
        guard let dir, try dir.info(name) != nil else { return nil }
        return try BundleData(dir.child(name))
    }
    private func key(_ harness: Harness, _ name: String) -> String { harness.base + "/" + name }
    private func asset(_ state: LibraryState, _ name: String) throws -> Asset? {
        let found = state.assets.first { $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) == name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        if let found, found.name != name { throw HubError("A similarly named skill is already in your library.") }
        return found
    }

    public func state() throws -> LibraryState { try locked { $0 } }
    public func preview(name: String, harness: Harness, deploy: Bool) throws -> Plan {
        try validate(name)
        return try locked { state in
            guard try harnessDirectory(harness) != nil else { throw HubError("\(harness.name) is not set up in this workspace: \(harness.base) is missing.") }
            let target = try snapshot(root(harness), name)
            let known = try asset(state, name)
            let bundle: BundleData
            if deploy {
                guard let known else { throw HubError("Import this skill into your library first.") }
                bundle = try revision(known.current)
                if let target, target.digest != bundle.digest && target.digest != state.deployments[key(harness, name)] {
                    throw HubError("Local changes detected. Review and import this harness copy before syncing.")
                }
            } else {
                guard let target else { throw HubError("The selected skill is missing.") }
                bundle = target
            }
            let previousBundle = deploy ? target : try known.map { try revision($0.current) }
            let oldEntries = Dictionary(uniqueKeysWithValues: (previousBundle?.entries ?? []).map { ($0.path, $0) })
            let newEntries = Dictionary(uniqueKeysWithValues: bundle.entries.map { ($0.path, $0) })
            let changes = Set(oldEntries.keys).union(newEntries.keys).sorted().compactMap { path -> String? in
                switch (oldEntries[path], newEntries[path]) {
                case (nil, .some): return "Add   " + path
                case (.some, nil): return "Remove   " + path
                case let (.some(old), .some(new)) where old.data != new.data || old.executable != new.executable:
                    return "Update   " + path
                default: return nil
                }
            }
            return Plan(name: name, harness: harness, digest: bundle.digest, previous: deploy ? target?.digest : known?.current,
                        files: bundle.entries.map(\.path), changes: changes, bytes: bundle.entries.reduce(0) { $0 + ($1.data?.count ?? 0) }, deploying: deploy)
        }
    }

    public func apply(_ plan: Plan) throws {
        try validate(plan.name)
        try locked { state in
            let target = try snapshot(root(plan.harness), plan.name)
            let known = try asset(state, plan.name)
            let id = key(plan.harness, plan.name)
            if !plan.deploying {
                guard let target, target.digest == plan.digest, known?.current == plan.previous else { throw HubError("Import preview is stale. Review again.") }
                try remember(target)
                update(&state, name: plan.name, digest: plan.digest)
                state.deployments[id] = plan.digest
                try save(state)
                return
            }
            guard known?.current == plan.digest, target?.digest == plan.previous else { throw HubError("Sync preview is stale. Review again.") }
            if target?.digest == plan.digest {
                state.deployments[id] = plan.digest
                try save(state)
                return
            }
            guard target == nil || target?.digest == state.deployments[id] else { throw HubError("This copy has independent changes.") }
            let content = try revision(plan.digest)
            guard let dir = try root(plan.harness, create: true) else { throw HubError("Harness directory disappeared.") }
            let txn = Transaction(harness: plan.harness, name: plan.name, stage: ".hub-" + UUID().uuidString, old: plan.previous, new: plan.digest)
            try content.materialize(in: dir.child(txn.stage, create: true))
            try vault.atomic("pending.json", encoder.encode(txn))
            // Atomic directory switch. The previous bundle stays in the stage until verified.
            let flags = target == nil ? RENAME_EXCL : RENAME_SWAP
            try check(renameatx_np(dir.fd, txn.stage, dir.fd, plan.name, UInt32(flags)) == 0, "Activate reviewed copy")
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
            try check(unlinkat(dir.fd, parts.last!, entry.data == nil ? AT_REMOVEDIR : 0) == 0, "Clear staged entry")
        }
        try check(unlinkat(parent.fd, name, AT_REMOVEDIR) == 0, "Clear staged directory")
    }
    private func recover(_ state: inout LibraryState) throws {
        guard try vault.info("pending.json") != nil else { return }
        let txn = try JSONDecoder().decode(Transaction.self, from: vault.readFile("pending.json", limit: 8192).0)
        try validate(txn.name)
        guard txn.stage.hasPrefix(".hub-"), UUID(uuidString: String(txn.stage.dropFirst(5))) != nil,
              let dir = try root(txn.harness) else { throw HubError("Cannot recover pending operation. Keep the vault and harness copies for review.") }
        let live = try snapshot(dir, txn.name)?.digest
        let staged = try snapshot(dir, txn.stage)?.digest
        if live == txn.new && (staged == txn.old || staged == nil) {
            state.deployments[key(txn.harness, txn.name)] = txn.new
            try save(state)
        } else if live != txn.old || staged != txn.new {
            throw HubError("A file changed during sync. Both copies were retained for manual review.")
        }
        // Clear journal before best-effort cleanup. A crash can leave a hidden backup,
        // never a partial live skill or a journal pointing at half-deleted files.
        try check(unlinkat(vault.fd, "pending.json", 0) == 0, "Complete transaction")
        try vault.flush()
        if staged != nil { try removeStage(dir, txn.stage) }
    }
    private func update(_ state: inout LibraryState, name: String, digest: String) {
        if let i = state.assets.firstIndex(where: { $0.name == name }) {
            if !state.assets[i].revisions.contains(digest) { state.assets[i].revisions.append(digest) }
            state.assets[i].current = digest
        } else { state.assets.append(Asset(id: UUID(), name: name, revisions: [digest], current: digest)) }
    }

    public func document(name: String) throws -> (String, String) {
        try locked { state in
            guard let known = try asset(state, name),
                  let data = try revision(known.current).entries.first(where: { $0.path == "SKILL.md" })?.data,
                  let text = String(data: data, encoding: .utf8) else { throw HubError("A UTF-8 SKILL.md is required for editing.") }
            return (known.current, text)
        }
    }
    public func edit(name: String, baseline: String, text: String) throws {
        try locked { state in
            guard try asset(state, name)?.current == baseline else { throw HubError("The skill changed. Reopen the editor.") }
            var bundle = try revision(baseline)
            let data = Data(text.utf8)
            guard data.count <= 4_194_304, let i = bundle.entries.firstIndex(where: { $0.path == "SKILL.md" }) else { throw HubError("Invalid skill document.") }
            bundle.entries[i] = Entry(path: "SKILL.md", data: data, executable: bundle.entries[i].executable)
            guard bundle.entries.reduce(0, { $0 + ($1.data?.count ?? 0) }) <= BundleData.byteLimit else { throw HubError("Bundle exceeds size limit.") }
            try remember(bundle)
            update(&state, name: name, digest: bundle.digest)
            try save(state)
        }
    }
    public func restore(name: String, baseline: String, to digest: String) throws {
        try locked { state in
            guard let existing = try asset(state, name), existing.current == baseline, existing.revisions.contains(digest) else { throw HubError("Refresh before restoring this revision.") }
            _ = try revision(digest)
            update(&state, name: name, digest: digest)
            try save(state)
        }
    }
    public func saveProfile(_ name: String, assets: [UUID]) throws {
        try component(name)
        try locked { state in
            guard !assets.isEmpty, Set(assets).isSubset(of: Set(state.assets.map(\.id))) else { throw HubError("Choose at least one library skill.") }
            state.profiles[name] = assets
            try save(state)
        }
    }
}

extension Library {
    private func checkedBackup(_ state: LibraryState) throws -> [String] {
        guard state.version == 1, Set(state.assets.map(\.id)).count == state.assets.count,
              Set(state.assets.map { $0.name.lowercased() }).count == state.assets.count else {
            throw HubError("Invalid backup manifest.")
        }
        var digests = Set<String>()
        for item in state.assets {
            try validate(item.name)
            guard item.revisions.contains(item.current) else { throw HubError("Backup is missing a current revision.") }
            for digest in item.revisions {
                guard digest.utf8.count == 64, digest.allSatisfy({ "0123456789abcdef".contains($0) }) else { throw HubError("Invalid backup revision.") }
                digests.insert(digest)
            }
        }
        let ids = Set(state.assets.map(\.id))
        for (name, members) in state.profiles {
            try component(name)
            guard Set(members).isSubset(of: ids) else { throw HubError("A backup profile references a missing skill.") }
        }
        return digests.sorted()
    }
    public func backup(to destination: URL) throws -> String {
        try locked { state in
            let parent = try Directory(home: destination)
            let suffix = UUID().uuidString
            let name = "Harness Hub Backup " + suffix
            let stage = ".hub-backup-" + suffix
            let backup = try parent.child(stage, create: true)
            let revisions = try backup.child("revisions", create: true)
            for digest in try checkedBackup(state) {
                try revision(digest).materialize(in: revisions.child(digest, create: true))
            }
            var archived = state
            archived.deployments = [:]
            try backup.atomic("library.json", encoder.encode(archived))
            try revisions.flush()
            try backup.flush()
            try check(renameatx_np(parent.fd, stage, parent.fd, name, UInt32(RENAME_EXCL)) == 0, "Finish backup")
            try parent.flush()
            return name
        }
    }

    public func restoreBackup(from source: URL) throws {
        try locked { state in
            guard state.assets.isEmpty, state.profiles.isEmpty else { throw HubError("Open a workspace with an empty library to restore an entire backup.") }
            let backup = try Directory(home: source)
            var archived = try JSONDecoder().decode(LibraryState.self, from: backup.readFile("library.json", limit: 8_388_608).0)
            let revisions = try backup.child("revisions")
            for digest in try checkedBackup(archived) {
                let content = try BundleData(revisions.child(digest))
                guard content.digest == digest else { throw HubError("Backup integrity check failed.") }
                try remember(content)
            }
            archived.deployments = [:]
            try save(archived)
        }
    }
}
