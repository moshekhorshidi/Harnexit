import Foundation

/// Splits text for a review at LF and CRLF only. Other separators, such as a lone
/// carriage return or U+2028, stay inside their line so no text loses its diff marker.
public func reviewLines(_ text: String) -> [Substring] {
  text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
}

/// Shows characters that can hide or reorder text, such as control characters,
/// bidirectional overrides and invisible tags, as `⟨U+202E⟩`.
public func revealingHidden<Text: StringProtocol>(_ text: Text) -> String {
  func hidden(_ value: UInt32) -> Bool {
    switch value {
    case 0x09, 0x0A: return false
    case 0...0x1F, 0x7F...0x9F, 0xAD, 0x061C, 0x180E, 0x200B, 0x200E...0x200F, 0x2028...0x202E,
      0x2060...0x206F, 0xFEFF, 0xE0000...0xE007F:
      return true
    default: return false
    }
  }
  guard text.unicodeScalars.contains(where: { hidden($0.value) }) else { return String(text) }
  var result = String.UnicodeScalarView()
  var scalars = text.unicodeScalars.makeIterator()
  var next = scalars.next()
  while let scalar = next {
    next = scalars.next()
    if scalar == "\r" && next == "\n" { continue }
    if hidden(scalar.value) {
      result.append(contentsOf: "⟨U+\(String(format: "%04X", scalar.value))⟩".unicodeScalars)
    } else {
      result.append(scalar)
    }
  }
  return String(result)
}

/// One side of a unified diff. Reads the marker as a byte: a combining character after
/// it would otherwise merge with it and hide the line.
public struct DiffLine: Equatable, Sendable {
  public enum Kind: Sendable { case context, added, removed, hunk, note }
  public let kind: Kind
  public let text: String
  public let original: String

  public init(_ line: Substring) {
    let rest = String(line.unicodeScalars.dropFirst())
    original = rest
    switch line.utf8.first {
    case UInt8(ascii: " "): (kind, text) = (.context, revealingHidden(rest))
    case UInt8(ascii: "+"): (kind, text) = (.added, revealingHidden(rest))
    case UInt8(ascii: "-"): (kind, text) = (.removed, revealingHidden(rest))
    case UInt8(ascii: "@"): (kind, text) = (.hunk, revealingHidden(line))
    default: (kind, text) = (.note, revealingHidden(line))
    }
  }

  /// The lines from the first hunk on, without Git's file header.
  public static func changes(in patch: String, limit: Int) -> ArraySlice<DiffLine> {
    reviewLines(patch).drop(while: { !$0.hasPrefix("@@") }).prefix(limit).map(DiffLine.init)[...]
  }
}
