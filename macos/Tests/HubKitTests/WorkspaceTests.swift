import Foundation
import Testing
@testable import HubKit

@Suite final class WorkspaceTests {
    var home: URL!
    var lib: Library!
    let name = "review"
    let fm = FileManager.default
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
    func importPlan() throws -> Plan { try lib.preview(name: name, harness: .claude, deploy: false) }
    func syncPlan() throws -> Plan { try lib.preview(name: name, harness: .cursor, deploy: true) }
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
        #expect(throws: (any Error).self) { try lib.preview(name: "..", harness: .cursor, deploy: false) }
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
    @Test func testMCPConfigurationIsExclusiveAndOffline() throws {
        for harness in Harness.allCases {
            let config = try MCPConfig(harness: harness, name: "docs", endpoint: "https://example.org/mcp")
            try config.create(in: home)
        #expect(try String(contentsOf: path(config.relativePath)) == config.text)
            #expect(throws: (any Error).self) { try config.create(in: home) }
        }
        #expect(throws: (any Error).self) { try MCPConfig(harness: .cursor, name: "docs", endpoint: "https://u:p@example.org") }
        #expect(throws: (any Error).self) { try MCPConfig(harness: .codex, name: "docs", endpoint: "https://example.org/?token=value") }
    }
}
