import CryptoKit
import Darwin
import Foundation
import SkillInventory

extension Directory {
  func readFile(_ name: String, limit: Int) throws -> (Data, Bool) {
    try component(name)
    let descriptor = openat(fd, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
    try check(descriptor >= 0, "Read \(name)")
    defer { close(descriptor) }
    var st = stat()
    try check(fstat(descriptor, &st) == 0, "Inspect file")
    guard st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1, st.st_size <= limit else {
      throw HubError("Unsupported file or size limit exceeded: \(name)")
    }
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 65536)
    while true {
      let count = Darwin.read(descriptor, &buffer, buffer.count)
      if count < 0 && errno == EINTR { continue }
      try check(count >= 0, "Read file")
      if count == 0 { break }
      guard result.count + count <= limit else { throw HubError("File exceeds size limit.") }
      result.append(contentsOf: buffer.prefix(count))
    }
    return (result, st.st_mode & 0o111 != 0)
  }

  func writeNew(_ name: String, _ data: Data, executable: Bool = false, mode: mode_t? = nil)
    throws
  {
    try component(name)
    let descriptor = openat(
      fd, name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
      mode ?? (executable ? 0o700 : 0o600))
    try check(descriptor >= 0, "Create \(name)")
    defer { close(descriptor) }
    try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
      var offset = 0
      while offset < buffer.count {
        let count = Darwin.write(
          descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
        if count < 0 && errno == EINTR { continue }
        try check(count > 0, "Write file")
        offset += count
      }
    }
    try check(fsync(descriptor) == 0, "Flush file")
  }

  func atomic(_ name: String, _ data: Data) throws {
    try component(name)
    let temp = ".hub-" + UUID().uuidString
    try writeNew(temp, data)
    defer { unlinkat(fd, temp, 0) }
    try check(renameat(fd, temp, fd, name) == 0, "Save \(name)")
    try flush()
  }
}

struct Entry {
  let path: String
  let data: Data?
  let executable: Bool
}

struct BundleData {
  static let byteLimit = 16 * 1024 * 1024
  var entries: [Entry]
  init(_ root: Directory, omitRootGit: Bool = false) throws {
    var files = [Entry]()
    var bytes = 0
    func walk(_ dir: Directory, _ prefix: String, _ depth: Int) throws {
      guard depth <= 12 else { throw HubError("Bundle is nested too deeply.") }
      for name in try dir.names(limit: 512) {
        if omitRootGit && depth == 0 && name == ".git" { continue }
        let path = prefix + name
        guard files.count < 512, name != ".git" else {
          throw HubError("Bundle contains repository data or too many entries.")
        }
        let type = try dir.info(name)?.st_mode
        switch type.map({ $0 & S_IFMT }) {
        case S_IFDIR:
          files.append(Entry(path: path, data: nil, executable: false))
          try walk(dir.child(name), path + "/", depth + 1)
        case S_IFREG:
          let (data, executable) = try dir.readFile(
            name, limit: min(4 * 1024 * 1024, Self.byteLimit - bytes))
          bytes += data.count
          files.append(Entry(path: path, data: data, executable: executable))
        default: throw HubError("Linked or special file in bundle: \(path)")
        }
      }
    }
    try walk(root, "", 0)
    guard files.contains(where: { $0.path == "SKILL.md" && $0.data != nil }) else {
      throw HubError("SKILL.md is missing.")
    }
    guard Set(files.map(\.path)).count == files.count else {
      throw HubError("The bundle contains equivalent filenames.")
    }
    entries = files
  }

  var importable: Self {
    var copy = self
    copy.entries.removeAll { $0.data != nil && $0.path.split(separator: "/").last == ".DS_Store" }
    return copy
  }
  var digest: String {
    var hash = SHA256()
    func append(_ data: Data) {
      var size = UInt64(data.count).bigEndian
      withUnsafeBytes(of: &size) { hash.update(bufferPointer: $0) }
      hash.update(data: data)
    }
    for item in entries {
      append(Data(item.path.utf8))
      append(Data([item.data == nil ? 0 : item.executable ? 2 : 1]))
      append(item.data ?? Data())
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }

  func materialize(in root: Directory) throws {
    for item in entries {
      let parts = item.path.split(separator: "/").map(String.init)
      var parent = root
      for part in parts.dropLast() { parent = try parent.child(part) }
      if let data = item.data {
        try parent.writeNew(parts.last!, data, executable: item.executable)
      } else {
        _ = try parent.child(parts.last!, create: true)
      }
      try parent.flush()
    }
    try root.flush()
  }
}
