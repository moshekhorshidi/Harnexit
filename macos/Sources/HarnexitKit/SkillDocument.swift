import Foundation
import SkillInventory
import Yams

private struct Header: Decodable {
  let name: String
  let description: String
}

public func skillSummary(_ text: String) -> String? {
  let lines = text.prefix(16385).replacingOccurrences(of: "\r\n", with: "\n").components(
    separatedBy: "\n")
  guard
    let end = lines.dropFirst().firstIndex(where: {
      $0.trimmingCharacters(in: .whitespacesAndNewlines) == "---"
    })
  else { return nil }
  let yaml = lines[1..<end].joined(separator: "\n")
  guard (try? ContextShare.checkHeader(yaml)) != nil else { return nil }
  return try? YAMLDecoder().decode(Header.self, from: yaml)
    .description
}
// Libyaml marks count Unicode scalars. Replace just the top-level name value,
// leaving comments, line endings, extra metadata and the body intact.
func renamedDocument(_ data: Data, from old: String, to name: String) throws -> Data {
  try validateSkillName(name)
  try validateDocument(data, name: old)
  let text = String(decoding: data, as: UTF8.self)
  guard let first = text.firstIndex(where: { $0.isNewline }),
    let end = text[first...].dropFirst().prefix(16_385).split(
      omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }
    ).first(where: { $0 == "---" })
  else { throw HubError("Cannot locate the YAML header.") }
  let start = text.index(after: first)
  let yaml = text[start..<end.startIndex]
  var ranges = [Range<Int>]()
  try ContextShare.checkHeader(String(yaml)) { ranges.append($0) }
  guard ranges.count == 1, let range = ranges.first, range.upperBound <= yaml.unicodeScalars.count
  else {
    throw HubError("Use one name field in the YAML header.")
  }
  let scalars = yaml.unicodeScalars
  let lower = scalars.index(start, offsetBy: range.lowerBound)
  let upper = scalars.index(start, offsetBy: range.upperBound)
  var result = text
  let suffix =
    yaml[lower..<upper].last?.isNewline == true ? String(yaml[lower..<upper].suffix(1)) : ""
  result.replaceSubrange(lower..<upper, with: name + suffix)
  let updated = Data(result.utf8)
  try validateDocument(updated, name: name)
  return updated
}

@discardableResult
func validateDocument(_ data: Data?, name expected: String? = nil) throws -> String {
  guard let data, let text = String(data: data, encoding: .utf8) else {
    throw HubError("SKILL.md must be UTF-8.")
  }
  let lines = text.prefix(16_385).replacingOccurrences(of: "\r\n", with: "\n").components(
    separatedBy: "\n"
  ).map {
    $0.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
  }
  guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
    throw HubError("SKILL.md requires YAML frontmatter with name and description (up to 16 KiB).")
  }
  let yaml = lines[1..<end].joined(separator: "\n")
  try ContextShare.checkHeader(yaml)
  guard yaml.utf8.count <= 16_384, let header = try? YAMLDecoder().decode(Header.self, from: yaml),
    !header.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
    header.description.count <= 1024
  else {
    throw HubError(
      "SKILL.md needs a name and a description of 1 to 1024 characters.")
  }
  let name = header.name
  try validateSkillName(name)
  if let expected, expected != name {
    throw HubError("The SKILL.md name must match the folder.")
  }
  return name
}

private func validateSkillName(_ name: String) throws {
  guard (1...64).contains(name.utf8.count),
    name.range(of: #"^[a-z0-9]+(-[a-z0-9]+)*\z"#, options: .regularExpression) != nil
  else {
    throw HubError(
      "Use 1 to 64 lowercase letters or digits, with single hyphens between words. Example: optimal-coder."
    )
  }
}

// Limit review work independently of bundle size. Large or binary changes keep
// their path-level summary. Review text stays in memory.
func textPreview(before: Data?, after: Data?) -> String? {
  guard (before?.count ?? 0) + (after?.count ?? 0) <= 24_576,
    let a = String(data: before ?? Data(), encoding: .utf8),
    let b = String(data: after ?? Data(), encoding: .utf8),
    !a.contains("\0"), !b.contains("\0"), !a.utf8.elementsEqual(b.utf8)
  else { return nil }
  var old = ArraySlice(a.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n"))
  var new = ArraySlice(b.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n"))
  // Compare bytes: Swift treats differently encoded accents as equal text.
  func same(_ left: String?, _ right: String?) -> Bool {
    guard let left, let right else { return false }
    return left.utf8.elementsEqual(right.utf8)
  }
  while same(old.first, new.first) {
    old.removeFirst()
    new.removeFirst()
  }
  while same(old.last, new.last) {
    old.removeLast()
    new.removeLast()
  }
  if old.isEmpty && new.isEmpty { return "Only line endings change." }
  var lines =
    old.prefix(24).map { "- " + revealingHidden($0) }
    + new.prefix(24).map { "+ " + revealingHidden($0) }
  if old.count > 24 || new.count > 24 { lines.append("… preview truncated") }
  if before != nil, a.contains("\r\n") != b.contains("\r\n") {
    lines.append("Line endings change too.")
  }
  return lines.joined(separator: "\n")
}
