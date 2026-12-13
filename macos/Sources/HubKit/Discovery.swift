import Foundation

public struct Installation: Identifiable {
    public var id: Harness { harness }
    public let harness: Harness
    public var present: Bool
    public var names: [String]
}
public func discover(home: URL, executable: URL) throws -> [Installation] {
    let task = Process(), pipe = Pipe()
    task.executableURL = executable
    task.arguments = ["discover", "--null", home.path]
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    try task.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw HubError("Discovery failed. Check read access to the selected folder and its skill directories.") }
    var rows = [Installation]()
    let fields = data.split(separator: 0)
    guard fields.count.isMultiple(of: 2) else { throw HubError("Invalid discovery response.") }
    for i in stride(from: 0, to: fields.count, by: 2) {
        guard let harness = Harness(rawValue: String(decoding: fields[i], as: UTF8.self)) else { throw HubError("Unknown harness.") }
        guard let value = String(data: fields[i+1], encoding: .utf8) else { throw HubError("A skill name is not valid UTF-8.") }
        if value == "present" || value == "absent" { rows.append(Installation(harness: harness, present: value == "present", names: [])) }
        else if value.hasPrefix("skill:"), let index = rows.firstIndex(where: { $0.harness == harness }) {
            rows[index].names.append(String(value.dropFirst(6)))
        } else { throw HubError("Invalid discovery row.") }
    }
    return rows
}
