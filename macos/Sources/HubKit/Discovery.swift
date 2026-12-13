import Foundation

public struct Installation: Identifiable {
    public var id: String { harness.id }
    public let harness: Harness
    public var present: Bool
    public var names: [String]
}

/// Runs the bundled helper and returns every supported harness with its installed skills.
public func discover(home: URL, executable: URL) throws -> [Installation] {
    let task = Process(), output = Pipe(), errors = Pipe()
    task.executableURL = executable
    task.arguments = ["discover", "--null", home.path]
    task.standardOutput = output
    task.standardError = errors
    try task.run()
    // The helper writes at most one short line to standard error, so reading the
    // two pipes in turn cannot block on a full buffer.
    let data = output.fileHandleForReading.readDataToEndOfFile()
    let message = errors.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else {
        let detail = String(decoding: message.prefix(1024), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        throw HubError(detail.isEmpty ? "Discovery failed. Check read access to the selected folder and its skill directories." : detail)
    }
    return try parseInventory(data)
}

/// Parses `harness discover --null` output. The format is documented in `apps/cli/src/main.rs`.
func parseInventory(_ data: Data) throws -> [Installation] {
    let invalid = HubError("Invalid discovery response.")
    guard data.last == 0 else { throw invalid }
    var fields = data.dropLast().split(separator: 0, omittingEmptySubsequences: false).makeIterator()
    func next() throws -> String {
        guard let field = fields.next(), let text = String(data: Data(field), encoding: .utf8) else { throw invalid }
        return text
    }
    guard try next() == "harness-hub-inventory", try next() == "2" else {
        throw HubError("The bundled inventory helper does not match this version of Harness Hub. Reinstall the app.")
    }
    var rows = [Installation]()
    while let tag = fields.next() {
        switch String(decoding: tag, as: UTF8.self) {
        case "harness":
            let harness = try Harness(id: next(), name: next(), base: next())
            let status = try next()
            guard status == "present" || status == "absent", !rows.contains(where: { $0.harness.id == harness.id }) else { throw invalid }
            rows.append(Installation(harness: harness, present: status == "present", names: []))
        case "skill":
            guard !rows.isEmpty, let field = fields.next() else { throw invalid }
            guard let name = String(data: Data(field), encoding: .utf8) else { throw HubError("A skill name is not valid UTF-8.") }
            rows[rows.count - 1].names.append(name)
        default:
            throw invalid
        }
    }
    return rows
}
