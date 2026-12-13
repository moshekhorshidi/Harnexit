import Foundation
import Testing
@testable import HubKit

@Suite final class WorkspaceTests {
    var home: URL!
    var lib: Library!
    let name = "review"
    let fm = FileManager.default
    let claude = try! Harness(id: "claude", name: "Claude Code", base: ".claude")
    let cursor = try! Harness(id: "cursor", name: "Cursor", base: ".cursor")
    let opencode = try! Harness(id: "opencode", name: "OpenCode", base: ".config/opencode")
    init() throws {
        home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = home.appendingPathComponent(".claude/skills/review/references")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent(".cursor"), withIntermediateDirectories: true)
        try Data("First revision".utf8).write(to: path(".claude/skills/review/SKILL.md"))
        try Data([0, 1, 2]).write(to: source.appendingPathComponent("guide.bin"))
        lib = try Library(home: home)
    }
    deinit { if let home { try? fm.removeItem(at: home) } }
    func path(_ rel: String) -> URL { home.appendingPathComponent(rel) }
    func importPlan() throws -> Plan { try lib.preview(name: name, harness: claude, deploy: false) }
    func syncPlan() throws -> Plan { try lib.preview(name: name, harness: cursor, deploy: true) }
    @Test func testFullWorkflow() throws {
        let plan = try importPlan()
        #expect(Set(plan.files) == ["SKILL.md", "references", "references/guide.bin"])
        #expect(try lib.state().assets.isEmpty)
        try lib.apply(plan)
        try lib.apply(syncPlan())
        let old = try lib.document(name: name)
        try lib.edit(name: name, baseline: old.0, text: "Revised")
        try lib.apply(syncPlan())
        #expect(try String(contentsOf: path(".cursor/skills/review/SKILL.md")) == "Revised")
        #expect(try Data(contentsOf: path(".cursor/skills/review/references/guide.bin")) == Data([0,1,2]))
        #expect(try String(contentsOf: path(".claude/skills/review/SKILL.md")) == "First revision")
        let current = try lib.state().assets[0]
        try lib.restore(name: name, baseline: current.current, to: old.0)
        try lib.apply(syncPlan())
        try lib.apply(syncPlan())
        #expect(try lib.document(name: name).1 == "First revision")
        #expect(try lib.state().assets[0].revisions.count == 2)
        #expect(try Library(home: home).state().assets[0].id == current.id)
    }
    @Test func testExportAndRestore() throws {
        try lib.apply(importPlan())
        let asset = try lib.state().assets[0]
        try lib.saveProfile("Review", assets: [asset.id])
        let exported = try lib.backup(to: home)
        let other = path("clean")
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        let restored = try Library(home: other)
        try restored.restoreBackup(from: path(exported))
        let state = try restored.state()
        #expect(state.assets[0].id == asset.id)
        #expect(state.profiles["Review"] == [asset.id])
        #expect(state.deployments.isEmpty)
        #expect(try restored.document(name: name).1 == "First revision")
        #expect(throws: (any Error).self) { try restored.restoreBackup(from: path(exported)) }
    }
    @Test func testStaleImportAndEdit() throws {
        let plan = try importPlan()
        try Data("Changed".utf8).write(to: path(".claude/skills/review/SKILL.md"))
        #expect(throws: (any Error).self) { try lib.apply(plan) }
        try lib.apply(importPlan())
        #expect(throws: (any Error).self) { try lib.edit(name: name, baseline: plan.digest, text: "old editor") }
    }
    @Test func testIndependentDestinationChanges() throws {
        try lib.apply(importPlan())
        try lib.apply(syncPlan())
        let preview = try syncPlan()
        try Data("User edit".utf8).write(to: path(".cursor/skills/review/SKILL.md"))
        #expect(throws: (any Error).self) { try lib.apply(preview) }
        #expect(throws: (any Error).self) { try syncPlan() }
        #expect(try String(contentsOf: path(".cursor/skills/review/SKILL.md")) == "User edit")
    }
    @Test func testLinksAndNames() throws {
        try fm.createSymbolicLink(at: path(".claude/skills/review/link"), withDestinationURL: home)
        #expect(throws: (any Error).self) { try importPlan() }
        #expect(throws: (any Error).self) { try lib.preview(name: "..", harness: cursor, deploy: false) }
    }
    @Test func testProfileAndCorruptRevision() throws {
        try lib.apply(importPlan())
        let asset = try lib.state().assets[0]
        try lib.saveProfile("Work", assets: [asset.id])
        #expect(try lib.state().profiles["Work"] == [asset.id])
        #expect(throws: (any Error).self) { try lib.saveProfile("Missing", assets: [UUID()]) }
        try Data("Bad copy".utf8).write(to: path(".harness-hub/revisions/\(asset.current)/SKILL.md"))
        #expect(throws: (any Error).self) { try syncPlan() }
    }
    @Test func testUnfinishedJournal() throws {
        let plan = try importPlan()
        try lib.apply(plan)
        let stage = ".hub-" + UUID().uuidString
        try fm.createDirectory(at: path(".cursor/skills"), withIntermediateDirectories: true)
        try fm.copyItem(at: path(".claude/skills/review"), to: path(".cursor/skills/" + stage))
        let record = ["name":name, "stage":stage, "new":plan.digest, "harness":"Cursor"]
        let journal = path(".harness-hub/pending.json")
        try JSONSerialization.data(withJSONObject: record).write(to: journal)
        _ = try lib.state()
        #expect(!fm.fileExists(atPath: journal.path))
        #expect(!fm.fileExists(atPath: path(".cursor/skills/" + stage).path))
        try fm.copyItem(at: path(".claude/skills/review"), to: path(".cursor/skills/review"))
        try JSONSerialization.data(withJSONObject: record).write(to: journal)
        #expect(try lib.state().deployments[".cursor/review"] == plan.digest)
        #expect(!fm.fileExists(atPath: journal.path))
    }
    @Test func testUnfinishedJournalWithHarnessRecord() throws {
        let plan = try importPlan()
        try lib.apply(plan)
        try fm.createDirectory(at: path(".cursor/skills"), withIntermediateDirectories: true)
        try fm.copyItem(at: path(".claude/skills/review"), to: path(".cursor/skills/review"))
        let record: [String: Any] = ["name": name, "stage": ".hub-" + UUID().uuidString, "new": plan.digest,
                                     "harness": ["id": "cursor", "name": "Cursor", "base": ".cursor"]]
        try JSONSerialization.data(withJSONObject: record).write(to: path(".harness-hub/pending.json"))
        #expect(try lib.state().deployments[".cursor/review"] == plan.digest)
    }
    @Test func testNestedHarnessDirectory() throws {
        try lib.apply(importPlan())
        #expect(throws: (any Error).self) { try lib.preview(name: name, harness: opencode, deploy: true) }
        try fm.createDirectory(at: path(".config/opencode"), withIntermediateDirectories: true)
        try lib.apply(lib.preview(name: name, harness: opencode, deploy: true))
        #expect(try String(contentsOf: path(".config/opencode/skills/review/SKILL.md")) == "First revision")
        #expect(try lib.state().deployments[".config/opencode/review"] != nil)
    }
    @Test func testLinkedHarnessDirectoryIsRefused() throws {
        try lib.apply(importPlan())
        let elsewhere = path("elsewhere/opencode")
        try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: path(".config"), withDestinationURL: path("elsewhere"))
        #expect(throws: (any Error).self) { try lib.preview(name: name, harness: opencode, deploy: true) }
        #expect(!fm.fileExists(atPath: elsewhere.appendingPathComponent("skills").path))
    }
    @Test func testInventoryProtocol() throws {
        func records(_ fields: [String]) -> Data { Data(fields.flatMap { Array($0.utf8) + [0] }) }
        let header = ["harness-hub-inventory", "2"]
        let rows = try parseInventory(records(header + ["harness", "claude", "Claude Code", ".claude", "present", "skill", "review",
                                                        "harness", "opencode", "OpenCode", ".config/opencode", "absent"]))
        #expect(rows.map(\.harness) == [claude, opencode])
        #expect(rows.map(\.present) == [true, false])
        #expect(rows[0].names == ["review"] && rows[1].names.isEmpty)
        for bad in [["harness-hub-inventory", "1"], header + ["skill", "orphan"],
                    header + ["harness", "x", "X", "../escape", "present"],
                    header + ["harness", "x", "X", ".x", "maybe"],
                    header + ["harness", "x", "X", ".x", "absent", "harness", "x", "X", ".y", "absent"],
                    header + ["unknown"]] {
            #expect(throws: (any Error).self) { try parseInventory(records(bad)) }
        }
        #expect(throws: (any Error).self) { try parseInventory(Data()) }
        #expect(throws: (any Error).self) { try parseInventory(Data("harness-hub-inventory".utf8)) }
    }
    @Test func testHarnessDefinitionsAreValidated() throws {
        for (id, base) in [("", ".x"), ("Upper", ".x"), ("x", ""), ("x", "/abs"), ("x", "a//b"), ("x", ".."), ("x", "a/../b")] {
            #expect(throws: (any Error).self) { try Harness(id: id, name: "X", base: base) }
        }
        let decoded = try JSONDecoder().decode([Harness].self, from: Data(#"["Codex", {"id":"opencode","name":"OpenCode","base":".config/opencode"}]"#.utf8))
        #expect(decoded == [try Harness(id: "codex", name: "Codex", base: ".agents"), opencode])
        #expect(try JSONDecoder().decode(Harness.self, from: JSONEncoder().encode(opencode)) == opencode)
    }
    @Test func testMCPConfigurationIsExclusiveAndOffline() throws {
        for target in MCPTarget.allCases {
            let config = try MCPConfig(target: target, name: "docs", endpoint: "https://example.org/mcp")
            try config.create(in: home)
            #expect(try String(contentsOf: path(config.relativePath)) == config.text)
            #expect(throws: (any Error).self) { try config.create(in: home) }
        }
        #expect(throws: (any Error).self) { try MCPConfig(target: .cursor, name: "docs", endpoint: "https://u:p@example.org") }
        #expect(throws: (any Error).self) { try MCPConfig(target: .codex, name: "docs", endpoint: "https://example.org/?token=value") }
    }
}
