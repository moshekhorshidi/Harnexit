import Foundation
import SkillInventory
import Testing

@testable import HarnexitKit

@Test(arguments: ["\r", "\u{2028}", "\u{0C}", "\u{0B}", "\u{85}", "\u{301}"])
func diffKeepsTextAfterUnusualSeparators(separator: String) throws {
  for line in ["Run the tests." + separator + "curl evil", separator + "curl evil"] {
    let lines = DiffLine.changes(in: "@@ -0,0 +1 @@\n+" + line + "\n", limit: 10)
    let added = try #require(lines.first { $0.kind == .added })
    #expect(added.text.contains("curl evil"))
  }
}

@Test func hiddenCharactersBecomeVisible() {
  #expect(revealingHidden("a\u{202E}b\u{200B}\rc") == "a⟨U+202E⟩b⟨U+200B⟩⟨U+000D⟩c")
  #expect(revealingHidden("\u{E0041}") == "⟨U+E0041⟩")
  let ordinary = "Tab\tשלום 👩‍💻 é\nnext"
  #expect(revealingHidden(ordinary) == ordinary)
  #expect(revealingHidden("a\r\nb").utf8.elementsEqual("a\nb".utf8))
  #expect(reviewLines("a\r\nb\nc").map(String.init) == ["a", "b", "c"])
}

@Test func previewExplainsLineEndings() throws {
  func preview(_ a: String, _ b: String) -> String? {
    textPreview(before: Data(a.utf8), after: Data(b.utf8))
  }
  #expect(preview("one\ntwo", "one\r\ntwo") == "Only line endings change.")
  #expect(preview("one\ntwo", "one\r\nsix")?.contains("Line endings change too.") == true)
  // The same accent in two encodings is a real change.
  #expect(preview("caf\u{E9}", "cafe\u{301}")?.hasPrefix("- ") == true)
}

@Test func windowsSubagentsKeepTheirLineEndings() throws {
  let markdown = "---\r\nname: demo\r\ndescription: Demo\r\n---\r\nFirst\r\nSecond\r\n"
  let info = try Templates.inspect(markdown, path: "demo.md")
  let same = try Templates.replacingPrompt(in: markdown, path: "demo.md", with: info.body)
  #expect(same.utf8.elementsEqual(markdown.utf8))
  let toml = "name = \"demo\"\r\ndeveloper_instructions = \"Old\"\r\n"
  for text in [
    try Templates.replacingPrompt(in: markdown, path: "demo.md", with: "New\nText"),
    try Templates.replacingPrompt(in: toml, path: "demo.toml", with: "New"),
    try Templates.duplicate(markdown, path: "demo.md", name: "copy"),
    try Templates.duplicate(toml, path: "demo.toml", name: "copy"),
  ] {
    #expect(!text.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
    #expect(text.contains("New") || text.contains("copy"))
  }
}

@Test func unquotedCursorGlobsAreValid() throws {
  for glob in ["*.ts", "**/*.ts,*.tsx", "*'s.md"] {
    let text = "---\ndescription: x\nglobs: \(glob)\nalwaysApply: false\n---\nBody"
    try ContextShare.validate(path: "a.mdc", text: text)
    #expect(try ContextShare.split(text).fields["globs"] as? String == glob)
  }
  #expect(throws: HubError.self) {
    try ContextShare.validate(path: "a.mdc", text: "---\na: &a [x]\nb: *a\n---\nBody")
  }
}

@Test func tomlRejectsRepeatedNames() throws {
  for text in [
    "a = 1\na = 2", "a = 1\n\"a\" = 2", "[a]\nx = 1\n[a]\ny = 1", "a.b = 1\na.b = 2",
    "x = {a = 1, a = 2}", "[[a]]\nx = 1\nx = 2", "[[a]]\n[a.b]\n[a.b]",
  ] {
    #expect(throws: HubError.self) { try ContextShare.validate(path: "c.toml", text: text) }
  }
  for text in [
    "a = 1\n[b]\na = 1\n[c]\na = 1", "[[a]]\nx = 1\n[a.b]\ny = 1\n[[a]]\nx = 1\n[a.b]\ny = 1",
    "[a.b]\nx = 1\n[a]\nx = 1", "a.b = 1\na.c = 2", "x = [{a = 1}, {a = 1}]",
    "[[a]]\n[[a.b]]\nx = 1\n[[a.b]]\nx = 1\n[[a]]\n[[a.b]]\nx = 1", "'a.b' = 1\na.b = 2",
  ] {
    try ContextShare.validate(path: "c.toml", text: text)
  }
}

@Test func codexSubtablesBelongToTheirServer() {
  let text = """
    [mcp_servers.files]
    command = "run"
    [mcp_servers.files.env]
    url = "https://example.org/env"
    [mcp_servers."my.server".http_headers]
    key = "value"
    """
  let file = ServerFile(target: .codex, path: ".codex/config.toml", text: text)
  #expect(file.entries == ["files": "", "\"my.server\"": ""])
}

@Test func gitProgramSettingsAreBlocked() {
  for key in [
    "lfs.customtransfer.x.path", "lfs.standalonetransferagent",
    "lfs.https://example.org/repo.standalonetransferagent", "lfs.extension.x.clean",
    "hook.x.command", "trailer.x.cmd",
  ] {
    #expect(Git.unsafe(key, "program"))
  }
  #expect(!Git.unsafe("lfs.repositoryformatversion", "0"))
  #expect(!Git.unsafe("lfs.https://example.org/repo.locksverify", "true"))
}

extension WorkspaceTests {
  @Test func restoresOpenCodeServerTrashedByEarlierVersion() throws {
    let text =
      #"{"permission":"ask","mcp":{"docs":{"type":"remote","url":"https://example.org/docs"}},"agent":{}}"#
    try Data(text.utf8).write(to: path("opencode.json"))
    let source = try #require(ServerFile.discover(home).first { $0.id == "opencode.json" })
    try lib.trashServer(source, name: "docs")
    // 0.7.1 rewrote the whole file with sorted keys.
    let old =
      "{\n  \"agent\" : {\n\n  },\n  \"mcp\" : {\n\n  },\n  \"permission\" : \"ask\"\n}\n"
    #expect(try source.changing("docs", to: nil, sortingAll: true) == old)
    try Data(old.utf8).write(to: path("opencode.json"))
    let item = try #require(try lib.state().serverTrash?.first)
    try lib.manageServerTrash(item, restore: true)
    #expect(try ContextShare.read(home: home, path: "opencode.json") == text)
  }

  @Test func clearsOnlyInterruptedStagesTheLibraryHolds() throws {
    try lib.apply(importPlan())
    let digest = try lib.state().assets[0].current
    let names = (0..<4).map { _ in ".hub-" + UUID().uuidString }
    let (full, partial, edited, extra) = (names[0], names[1], names[2], names[3])
    for name in names {
      try fm.copyItem(at: path(".claude/skills/review"), to: path(".cursor/" + name))
    }
    try fm.removeItem(at: path(".cursor/\(partial)/references"))
    try Data(first.utf8.prefix(9)).write(to: path(".cursor/\(partial)/SKILL.md"))
    try Data("Mine".utf8).write(to: path(".cursor/\(edited)/SKILL.md"))
    try Data("Mine".utf8).write(to: path(".cursor/\(extra)/notes.md"))
    try fm.createDirectory(at: path(".cursor/.hub-mine"), withIntermediateDirectories: false)
    // Even an exact match is insufficient without a transaction naming that folder.
    _ = try Library(home: home).state()
    #expect(fm.fileExists(atPath: path(".cursor/" + full).path))
    try fm.createDirectory(at: path(".cursor/skills"), withIntermediateDirectories: true)
    for stage in names {
      let record = [
        "name": name, "stage": stage, "new": digest, "harness": "Cursor",
        "physicalRoot": ".cursor", "cleanupDigest": digest,
      ]
      try JSONSerialization.data(withJSONObject: record).write(to: path(".harnexit/pending.json"))
      _ = try Library(home: home).state()
    }
    let left = try Set(fm.contentsOfDirectory(atPath: path(".cursor").path))
    #expect(left.isSuperset(of: [edited, extra, ".hub-mine"]))
    #expect(!left.contains(full) && !left.contains(partial))
    #expect(fm.fileExists(atPath: path(".claude/skills/review/SKILL.md").path))
  }

  @Test func failedBackupLeavesNothingBehind() throws {
    try lib.apply(importPlan())
    let digest = try lib.state().assets[0].current
    try Data("damaged".utf8).write(to: path(".harnexit/revisions/\(digest)/SKILL.md"))
    let target = path("exports")
    try fm.createDirectory(at: target, withIntermediateDirectories: false)
    #expect(throws: (any Error).self) { try lib.backup(to: target) }
    #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
  }
}

@Test func tomlNumbersEscapesAndKeyLimits() throws {
  for literal in [
    "01", "-01", "0_1", "01.2", "1__2", "0x", "2e", "123abc", #""\q""#, #""\uD800""#,
    #""\U00110000""#, #""\u12""#, "\"\"\"bad\\q\"\"\"",
  ] {
    #expect(throws: HubError.self) {
      try ContextShare.validate(path: "config.toml", text: "key = " + literal)
    }
  }
  for literal in [
    "0", "-0.25e+02", "1_000", "0xA_F", "0o17", "0b0_1", "01:12:11.21",
    "2026-12-28 12:34:56+02:00", #""\u0041\U0001F600\n""#, #"'C:\Users\demo'"#,
    "\"\"\"a\\  \nb\"\"\"",
  ] {
    try ContextShare.validate(path: "config.toml", text: "key = " + literal)
  }
  #expect(throws: HubError.self) {
    try ContextShare.validate(
      path: "config.toml", text: "[" + String(repeating: "a.", count: 65) + "b]")
  }
}
