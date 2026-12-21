import Foundation
import SkillInventory

enum ShareSafety {
  private static let limit = 32 * 1024 * 1024
  // Require an actual credential format, a quoted assignment, or a token-like bare value.
  private static let patterns = [
    #"(?im)(?:^|[,{\h])["']?(?:password|passwd|pwd)["']?\h*[:=]\h*(?:["'][^$"'\r\n]+["']|[a-z0-9._!@+/-]+(?=\h*(?:$|[,}#])))"#,
    #"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----"#,
    #"\b(?:github_pat_|gh[pousr]_|sk-|xox[baprs]-|AIza|glpat-)[A-Za-z0-9_-]{12,}"#,
    #"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b"#,
    #"(?i)\bbearer[ \t]+[a-z0-9+/._=-]{12,}"#,
    #"(?i)\bbasic[ \t]+[a-z0-9+/]{8,}={1,2}"#,
    #"(?i)authorization["']?\s*[:=]\s*["']?(?:basic|bearer)[ \t]+[a-z0-9+/._=-]{8,}"#,
    #"(?i)https?://[^\s/:@]+:[^\s/@]+@"#,
    #"(?i)(?:api[_-]?key|access[_-]?key|token|password|passwd|secret|authorization|private[_-]?key)["']?\s*[:=]\s*(?:["'][^$\s"']{8,}["']|(?=[a-z0-9._/+!=-]*[0-9_/+!=-])[a-z0-9._/+!=-]{12,})"#,
  ].map { try! NSRegularExpression(pattern: $0) }

  static func check(_ text: String, location: String) throws {
    let range = NSRange(text.startIndex..., in: text)
    let first = patterns.compactMap { $0.firstMatch(in: text, range: range)?.range.location }.min()
    if let first {
      let line = text.utf16.prefix(first).reduce(1) { $1 == 10 ? $0 + 1 : $0 }
      throw HubError(
        "Sharing blocked. Possible credential in \(location), line \(line). Remove it from the file and any outgoing commits. Use a placeholder such as ${ENV_VAR} where supported."
      )
    }
  }

  private static func inspect(_ data: Data, location: String) throws {
    // Recognize image signatures rather than exempting anything with an image extension.
    if data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) || data.starts(with: [255, 216, 255])
      || data.starts(with: "GIF89a".utf8) || data.starts(with: "GIF87a".utf8)
      || (data.starts(with: "RIFF".utf8) && data.dropFirst(8).starts(with: "WEBP".utf8))
    {
      return
    }
    guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
      throw HubError(
        "Cannot inspect \(location). Unsupported binary or non-UTF-8 text. Review it in a trusted Git client."
      )
    }
    if text.hasPrefix("version https://git-lfs.github.com/spec/v1") {
      throw HubError(
        "Git LFS pointer in \(location). Use a Git LFS client to upload the file and its contents.")
    }
    try check(text, location: location)
  }

  static func files(_ root: URL, paths: [String]) throws {
    let dir = try Directory(home: root)
    for path in paths {
      if let data = try ContextShare.fileData(dir, path, limit: limit) {
        try inspect(data, location: path)
      }
    }
  }

  // Batch metadata and contents separately so both memory and process counts stay bounded.
  static func outgoing(_ git: Git, head: String, excludeOrigin: Bool = true) throws {
    let listing = try git.text(
      ["rev-list", "--objects", head] + (excludeOrigin ? ["--not", "--remotes=origin"] : []))
    let rows = listing.split(separator: "\n").map { $0.split(separator: " ", maxSplits: 1) }
    let invalid = HubError("Cannot verify outgoing Git objects. Refresh the repository and retry.")
    var pending = [String]()
    var sizes = [Int]()
    var locations = [String]()
    var total = 0
    func flush() throws {
      guard !pending.isEmpty else { return }
      let data = try git.run(
        ["cat-file", "--batch"], input: Data((pending.joined(separator: "\n") + "\n").utf8))
      var cursor = 0
      for i in pending.indices {
        guard let end = data[cursor...].firstIndex(of: 10),
          data[cursor..<end].starts(with: pending[i].utf8)
        else { throw invalid }
        let start = end + 1
        cursor = start + sizes[i]
        guard cursor < data.count, data[cursor] == 10 else { throw invalid }
        try inspect(data.subdata(in: start..<cursor), location: locations[i])
        cursor += 1
      }
      pending = []
      sizes = []
      locations = []
      total = 0
    }
    guard !rows.isEmpty else { return }
    let request = rows.map { String($0[0]) }.joined(separator: "\n") + "\n"
    let info = try git.run(["cat-file", "--batch-check"], input: Data(request.utf8))
    let headers = String(decoding: info, as: UTF8.self).split(separator: "\n")
    guard headers.count == rows.count else { throw invalid }
    for (row, header) in zip(rows, headers) {
      let parts = header.split(separator: " ")
      guard parts.count == 3, parts[0] == row[0], let size = Int(parts[2]), size >= 0 else {
        throw invalid
      }
      if parts[1] == "tree" { continue }
      let location = row.count > 1 ? String(row[1]) : "commit " + String(row[0].prefix(12))
      guard size <= limit else {
        throw HubError("\(location) exceeds the 32 MiB inspection limit.")
      }
      if total + size > limit || pending.count >= 512 { try flush() }
      pending.append(String(row[0]))
      sizes.append(size)
      locations.append(location)
      total += size
    }
    try flush()
  }
}
