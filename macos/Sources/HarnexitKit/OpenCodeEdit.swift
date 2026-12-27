import Foundation

extension ServerFile {
  /// Input has already passed strict JSON and unique-key checks. Replace only
  /// the top-level mcp object. OpenCode permission precedence depends on order.
  func replacingMCP(_ object: Object) throws -> String {
    let failure = HubError("Use the file editor to preserve OpenCode settings.")
    guard let servers = object["mcp"] as? Object else { throw failure }
    let replacement = try JSONSerialization.data(
      withJSONObject: servers, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    var bytes = Array(original.utf8)
    var depth = 0
    var stringStart: Int?
    var escaped = false
    var key: String?
    var start: Int?
    var region: Range<Int>?
    for (i, byte) in bytes.enumerated() {
      if let begin = stringStart {
        if escaped {
          escaped = false
        } else if byte == 92 {
          escaped = true
        } else if byte == 34 {
          stringStart = nil
          if depth == 1 && key == nil {
            key = try JSONDecoder().decode(String.self, from: Data(bytes[begin...i]))
          }
        }
        continue
      }
      switch byte {
      case 34: stringStart = i
      case 123, 91:
        if depth == 1 && key == "mcp" { start = i }
        depth += 1
      case 125, 93:
        depth -= 1
        if depth == 1, let begin = start {
          region = begin..<(i + 1)
          start = nil
        }
        if depth == 0 && region == nil {
          guard object.count > 1 || key == nil else { throw failure }
          region = i..<i
        }
      case 44 where depth == 1: key = nil
      default: break
      }
    }
    guard let region else { throw failure }
    if region.isEmpty {
      let prefix = object.count > 1 ? ",\n" : "\n"
      bytes.insert(
        contentsOf: Array((prefix + "\"mcp\": ").utf8) + replacement, at: region.lowerBound)
    } else {
      bytes.replaceSubrange(region, with: replacement)
    }
    let result = String(decoding: bytes, as: UTF8.self)
    guard NSDictionary(dictionary: try Self.object(result)).isEqual(to: object) else {
      throw failure
    }
    return result
  }
}
