import Foundation
import SkillInventory
import Yams

private struct Header: Decodable {
  let name: String
  let description: String
}

public func skillSummary(_ text: String) -> String? {
  let lines = text.prefix(16385).components(separatedBy: "\n")
  guard
    let end = lines.dropFirst().firstIndex(where: {
      $0.trimmingCharacters(in: .whitespacesAndNewlines) == "---"
    })
  else { return nil }
  return try? YAMLDecoder().decode(Header.self, from: lines[1..<end].joined(separator: "\n"))
    .description
}
func validateDocument(_ data: Data?, name: String) throws {
  guard let data, let text = String(data: data, encoding: .utf8) else {
    throw HubError("SKILL.md must be UTF-8.")
  }
  let lines = text.prefix(16_385).components(separatedBy: "\n").map {
    $0.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
  }
  guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
    throw HubError("SKILL.md requires YAML frontmatter with name and description (up to 16 KiB).")
  }
  let yaml = lines[1..<end].joined(separator: "\n")
  guard yaml.utf8.count <= 16_384, let header = try? YAMLDecoder().decode(Header.self, from: yaml),
    header.name == name, (1...64).contains(name.utf8.count),
    name.range(of: #"^[a-z0-9]+(-[a-z0-9]+)*$"#, options: .regularExpression) != nil,
    !header.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
    header.description.count <= 1024
  else {
    throw HubError(
      "SKILL.md needs a valid name matching the folder and a description of 1 to 1024 characters.")
  }
}

// Limit review work independently of bundle size. Large or binary changes keep
// their path-level summary. Review text stays in memory.
func textPreview(before: Data?, after: Data?) -> String? {
  guard (before?.count ?? 0) + (after?.count ?? 0) <= 24_576,
    let a = String(data: before ?? Data(), encoding: .utf8),
    let b = String(data: after ?? Data(), encoding: .utf8),
    !a.contains("\0"), !b.contains("\0"), a != b
  else { return nil }
  var old = ArraySlice(a.components(separatedBy: "\n"))
  var new = ArraySlice(b.components(separatedBy: "\n"))
  while let line = old.first, line == new.first {
    old.removeFirst()
    new.removeFirst()
  }
  while let line = old.last, line == new.last {
    old.removeLast()
    new.removeLast()
  }
  var lines =
    old.prefix(24).map { "- " + $0.prefix(240) } + new.prefix(24).map { "+ " + $0.prefix(240) }
  if old.count > 24 || new.count > 24 { lines.append("… preview truncated") }
  return lines.joined(separator: "\n")
}
