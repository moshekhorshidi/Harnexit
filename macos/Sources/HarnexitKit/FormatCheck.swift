import Foundation
import SkillInventory

extension ContextShare {
  /// Refuses text its tool couldn't load: JSON and JSONC that don't parse,
  /// TOML with an unclosed string or a line that isn't a table or a key, and
  /// Markdown whose YAML header doesn't parse.
  public static func validate(path: String, text: String) throws {
    let name = String(path.split(separator: "/").last ?? "")
    if name.hasSuffix(".json") || name.hasSuffix(".jsonc") {
      // OpenCode reads comments in opencode.json as well as opencode.jsonc.
      let comments = name.hasSuffix(".jsonc") || name.hasPrefix("opencode")
      let clean = comments ? withoutJSONComments(text) : text
      do {
        let value = try JSONSerialization.jsonObject(with: Data(clean.utf8))
        guard value is [String: Any] else {
          throw HubError("\(name) must hold a JSON object, between { and }.")
        }
      } catch let error as HubError {
        throw error
      } catch {
        let detail = (error as NSError).userInfo["NSDebugDescription"] as? String
        throw HubError(
          "\(name) isn't valid JSON" + (detail.map { ": " + $0 } ?? ".")
            + (comments ? "" : " Comments aren't allowed in this file."))
      }
    } else if name.hasSuffix(".toml") {
      var check = TOMLCheck(text)
      try check.run(name)
    } else if name.hasSuffix(".md") || name.hasSuffix(".mdc") {
      _ = try split(text)
    }
  }
}

/// Structural TOML validation with line numbers and bounded container nesting.
struct TOMLCheck {
  private let text: [Character]
  private var index = 0
  private var line = 1
  // Tables are unique. Keep only current-table keys to avoid copying long prefixes per key.
  private var tables = Set<[String]>()
  private var keys = Set<[String]>()
  private var lists = [[String]: Int]()

  init(_ text: String) { self.text = Array(text.replacingOccurrences(of: "\r\n", with: "\n")) }

  private var current: Character? { index < text.count ? text[index] : nil }
  private func peek(_ offset: Int = 0) -> Character? {
    index + offset < text.count ? text[index + offset] : nil
  }
  private mutating func advance() {
    if current == "\n" { line += 1 }
    index += 1
  }
  private func fail(_ name: String, _ message: String) -> HubError {
    HubError("Line \(line) of \(name): \(message)")
  }
  private mutating func spaces() {
    while current == " " || current == "\t" || current == "\r" { advance() }
  }
  /// Spaces, newlines and comments, as allowed inside arrays.
  private mutating func gaps() {
    while let character = current {
      if character == "#" {
        while current != nil && current != "\n" { advance() }
      } else if character.isWhitespace {
        advance()
      } else {
        return
      }
    }
  }
  private mutating func endOfLine(_ name: String) throws {
    spaces()
    if current == "#" { while current != nil && current != "\n" { advance() } }
    guard current == nil || current == "\n" else {
      throw fail(name, "unexpected text after the value.")
    }
  }

  /// The full name of a table, with the current item of any [[list]] it sits in.
  private func resolved(_ path: [String]) -> [String] {
    path.reduce(into: []) { result, part in
      result.append(part)
      if let count = lists[result] { result.append("[\(count)]") }
    }
  }

  mutating func run(_ name: String) throws {
    var table = [String]()
    while current != nil {
      spaces()
      guard let character = current else { break }
      if character == "\n" {
        advance()
        continue
      }
      if character == "#" {
        try endOfLine(name)
        continue
      }
      if character == "[" {
        advance()
        keys.removeAll(keepingCapacity: true)
        let array = current == "["
        if array { advance() }
        spaces()
        let path = try key(name)
        spaces()
        guard current == "]" else { throw fail(name, "close the table name with ].") }
        advance()
        if array {
          guard current == "]" else { throw fail(name, "close the table name with ]].") }
          advance()
          let list = resolved(Array(path.dropLast())) + path.suffix(1)
          lists[list, default: 0] += 1
          table = resolved(path)
        } else {
          table = resolved(path)
          guard tables.insert(table).inserted else {
            throw fail(name, "the table [\(path.joined(separator: "."))] is already defined.")
          }
        }
        try endOfLine(name)
        continue
      }
      let path = try key(name)
      guard keys.insert(path).inserted else {
        throw fail(name, "\(path.joined(separator: ".")) is already set in this table.")
      }
      spaces()
      guard current == "=" else { throw fail(name, "put = between the key and its value.") }
      advance()
      spaces()
      try value(name)
      try endOfLine(name)
    }
  }

  /// A bare, quoted or dotted key.
  private mutating func key(_ name: String) throws -> [String] {
    var parts = [String]()
    repeat {
      guard parts.count < 64 else { throw fail(name, "a dotted name exceeds 64 levels.") }
      spaces()
      if current == "\"" || current == "'" {
        let start = index
        try string(name, multiline: false)
        let raw = String(text[start..<index])
        // Keep the quotes when escapes could give two spellings different meanings.
        parts.append(raw.contains("\\") ? raw : String(raw.dropFirst().dropLast()))
      } else {
        let start = index
        while let character = current,
          character.isLetter || character.isNumber || character == "_" || character == "-"
        {
          advance()
        }
        guard index > start else { throw fail(name, "expected a key name.") }
        parts.append(String(text[start..<index]))
      }
      spaces()
      guard current == "." else { return parts }
      advance()
    } while true
  }

  private mutating func value(_ name: String, depth: Int = 0) throws {
    guard let character = current else { throw fail(name, "a value is missing.") }
    if (character == "[" || character == "{") && depth >= 64 {
      throw fail(name, "lists and inline tables can be nested at most 64 levels deep.")
    }
    switch character {
    case "\"", "'":
      try string(name, multiline: peek(1) == character && peek(2) == character)
    case "[":
      let opening = line
      advance()
      gaps()
      while current != "]" {
        guard current != nil else {
          line = opening
          throw fail(name, "this list is never closed with ].")
        }
        try value(name, depth: depth + 1)
        gaps()
        if current == nil {
          line = opening
          throw fail(name, "this list is never closed with ].")
        }
        if current == "," {
          advance()
          gaps()
        } else if current != "]" {
          throw fail(name, "separate list items with commas.")
        }
      }
      advance()
    case "{":
      advance()
      spaces()
      var fields = Set<[String]>()
      while current != "}" {
        guard current != nil, current != "\n" else {
          throw fail(name, "close the inline table with } on the same line.")
        }
        let path = try key(name)
        guard fields.insert(path).inserted else {
          throw fail(name, "\(path.joined(separator: ".")) is already set in this table.")
        }
        spaces()
        guard current == "=" else { throw fail(name, "put = between the key and its value.") }
        advance()
        spaces()
        try value(name, depth: depth + 1)
        spaces()
        if current == "," {
          advance()
          spaces()
        } else if current != "}" {
          throw fail(name, "separate inline table entries with commas.")
        }
      }
      advance()
    default:
      // Numbers, booleans, dates and times.
      let start = index
      while let next = current,
        next.isLetter || next.isNumber || "+-_.:".contains(next)
          || (next == " " && index - start == 10 && peek(1)?.isNumber == true
            && text[start + 4] == "-")
      {
        advance()
      }
      let token = String(text[start..<index])
      guard !token.isEmpty else { throw fail(name, "a value is missing or isn't quoted.") }
      let words = ["true", "false", "inf", "+inf", "-inf", "nan", "+nan", "-nan"]
      guard
        words.contains(token)
          || Self.literal.firstMatch(
            in: token, range: NSRange(location: 0, length: token.utf16.count)) != nil
      else { throw fail(name, "invalid number or date. Put text in quotes.") }
    }
  }

  // Structural validation only. Possessive repetitions keep long numbers linear.
  private static let literal: NSRegularExpression = {
    let digits = #"[0-9](?:_?[0-9])*+"#
    let decimal = #"[+-]?(?:0|[1-9](?:_?[0-9])*+)(?:\.\#(digits))?(?:[eE][+-]?\#(digits))?"#
    let base = #"0(?:x[0-9A-Fa-f](?:_?[0-9A-Fa-f])*+|o[0-7](?:_?[0-7])*+|b[01](?:_?[01])*+)"#
    let date = #"[0-9]{4}-[0-9]{2}-[0-9]{2}"#
    let time = #"[0-9]{2}:[0-9]{2}(?::[0-9]{2}(?:\.[0-9]++)?)?"#
    let stamp = #"\#(date)(?:[Tt ]\#(time)(?:[Zz]|[+-][0-9]{2}:[0-9]{2})?)?"#
    return try! NSRegularExpression(pattern: #"\A(?:\#(decimal)|\#(base)|\#(stamp)|\#(time))\z"#)
  }()

  private mutating func escape(_ name: String, multiline: Bool) throws {
    advance()
    if multiline && (current == "\n" || current == " " || current == "\t") {
      spaces()
      guard current == "\n" else { throw fail(name, "expected a line continuation.") }
      advance()
      return
    }
    guard let code = current else { throw fail(name, "unfinished escape.") }
    advance()
    if "btnfre\"\\".contains(code) { return }
    let size: Int
    switch code {
    case "x": size = 2
    case "u": size = 4
    case "U": size = 8
    default: throw fail(name, "unknown escape. Use a literal string for backslashes.")
    }
    var value: UInt32 = 0
    for _ in 0..<size {
      guard let character = current, character.isASCII, let digit = character.hexDigitValue else {
        throw fail(name, "expected a hexadecimal escape.")
      }
      value = value * 16 + UInt32(digit)
      advance()
    }
    guard Unicode.Scalar(value) != nil else { throw fail(name, "invalid Unicode scalar.") }
  }

  private mutating func string(_ name: String, multiline: Bool) throws {
    guard let quote = current else { return }
    let opening = line
    if multiline {
      advance()
      advance()
      advance()
      while current != nil {
        if quote == "\"" && current == "\\" {
          try escape(name, multiline: true)
          continue
        }
        if current == quote && peek(1) == quote && peek(2) == quote {
          advance()
          advance()
          advance()
          // Up to two more quotes may belong to the string.
          while current == quote { advance() }
          return
        }
        advance()
      }
      line = opening
      throw fail(name, "this multi-line string is never closed.")
    }
    advance()
    while let character = current, character != "\n" {
      if quote == "\"" && character == "\\" {
        try escape(name, multiline: false)
        continue
      }
      advance()
      if character == quote { return }
    }
    throw fail(name, "close the string with \(quote) on the same line.")
  }
}
