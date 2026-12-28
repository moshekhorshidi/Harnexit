import Foundation
import SkillInventory

/// Splits text for a review at LF and CRLF only. Other separators, such as a lone
/// carriage return or U+2028, stay inside their line so no text loses its diff marker.
public func reviewLines(_ text: String) -> [Substring] {
  text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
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
