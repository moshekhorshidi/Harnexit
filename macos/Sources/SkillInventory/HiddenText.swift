import Foundation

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
