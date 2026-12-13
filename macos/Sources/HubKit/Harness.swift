import Foundation

/// A coding agent whose skills Harness Hub manages.
///
/// The app has no list of its own: supported harnesses come from the bundled
/// `harness` helper (`ADAPTERS` in `crates/core/src/lib.rs`) through `discover`.
public struct Harness: Hashable, Identifiable, Sendable {
    /// Stable identifier from the helper registry, such as `claude`.
    public let id: String
    /// Name shown to people, such as `Claude Code`.
    public let name: String
    /// Harness directory relative to the workspace, such as `.claude` or `.config/opencode`.
    public let base: String

    public init(id: String, name: String, base: String) throws {
        guard !id.isEmpty, id.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }),
              !name.isEmpty, !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw HubError("Invalid harness definition.")
        }
        for part in base.split(separator: "/", omittingEmptySubsequences: false) { try component(String(part)) }
        self.id = id
        self.name = name
        self.base = base
    }

    var components: [String] { base.split(separator: "/").map(String.init) }
    /// Skills directory relative to the workspace.
    public var skillsPath: String { base + "/skills" }
}

extension Harness: Codable {
    private enum Keys: String, CodingKey { case id, name, base }
    /// Journals written by version 0.1.0 identify the harness by display name only.
    private static let legacy = ["Claude Code": ("claude", ".claude"), "Cursor": ("cursor", ".cursor"), "Codex": ("codex", ".agents")]

    public init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            guard let (id, base) = Self.legacy[name] else { throw HubError("Unknown harness in an unfinished operation.") }
            try self.init(id: id, name: name, base: base)
            return
        }
        let values = try decoder.container(keyedBy: Keys.self)
        try self.init(id: values.decode(String.self, forKey: .id), name: values.decode(String.self, forKey: .name),
                      base: values.decode(String.self, forKey: .base))
    }
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Keys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(base, forKey: .base)
    }
}
