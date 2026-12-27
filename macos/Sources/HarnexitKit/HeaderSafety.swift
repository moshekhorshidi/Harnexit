import CYaml
import Foundation

extension ContextShare {
  /// Inspect parser events before Yams constructs a recursive value graph.
  static func checkHeader(_ yaml: String) throws {
    guard yaml.utf8.count <= 64 * 1024 else { throw HubError("YAML header exceeds 64 KiB.") }
    var parser = yaml_parser_t()
    guard yaml_parser_initialize(&parser) != 0 else { throw HubError("Cannot read YAML.") }
    defer { yaml_parser_delete(&parser) }
    try yaml.utf8CString.withUnsafeBytes { bytes in
      yaml_parser_set_input_string(
        &parser, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count - 1)
      var depth = 0
      for _ in 0..<8192 {
        var event = yaml_event_t()
        guard yaml_parser_parse(&parser, &event) != 0 else {
          throw HubError("Invalid YAML header.")
        }
        defer { yaml_event_delete(&event) }
        switch event.type {
        case YAML_STREAM_END_EVENT: return
        case YAML_ALIAS_EVENT:
          throw HubError("YAML aliases are unsupported. Replace references with literal values.")
        case YAML_MAPPING_START_EVENT, YAML_SEQUENCE_START_EVENT:
          depth += 1
          guard depth <= 64 else { throw HubError("YAML header exceeds 64 nesting levels.") }
        case YAML_MAPPING_END_EVENT, YAML_SEQUENCE_END_EVENT: depth -= 1
        default: break
        }
      }
      throw HubError("Too many entries in YAML header.")
    }
  }
}
