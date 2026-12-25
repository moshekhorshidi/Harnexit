import Foundation

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

public struct HubError: LocalizedError {
  let reason: String
  public init(_ reason: String) { self.reason = reason }
  public var errorDescription: String? { reason }
}

package func check(_ success: Bool, _ action: String) throws {
  if !success { throw HubError("\(action): \(String(cString: strerror(errno)))") }
}

package func component(_ name: String) throws {
  guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
    !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
    name.utf8.count <= 255
  else { throw HubError("Invalid file name.") }
}

package final class Directory {
  package let fd: Int32
  package private(set) var isUserHome = false
  init(fd: Int32) { self.fd = fd }
  package convenience init(home: URL) throws {
    let descriptor = open(home.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    try check(descriptor >= 0, "Open selected folder")
    self.init(fd: descriptor)
    isUserHome =
      home.standardizedFileURL.path
      == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
  }
  deinit { close(fd) }

  package func child(_ name: String, create: Bool = false) throws -> Directory {
    try component(name)
    if create {
      if mkdirat(fd, name, 0o700) == 0 {
        try flush()
      } else if errno != EEXIST {
        try check(false, "Create directory \(name)")
      }
    }
    let descriptor = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    try check(descriptor >= 0, "Open directory \(name)")
    return Directory(fd: descriptor)
  }

  package func info(_ name: String) throws -> stat? {
    try component(name)
    var result = stat()
    if fstatat(fd, name, &result, AT_SYMLINK_NOFOLLOW) == 0 { return result }
    if errno == ENOENT { return nil }
    try check(false, "Inspect \(name)")
    return nil
  }

  package func names(limit: Int) throws -> [String] {
    try listing(limit: limit, partial: false).names
  }

  package func listing(limit: Int, partial: Bool) throws -> (
    names: [String], inspected: Int, truncated: Bool
  ) {
    let copy = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    try check(copy >= 0, "List directory")
    guard let stream = fdopendir(copy) else {
      close(copy)
      throw HubError("Cannot list directory.")
    }
    defer { closedir(stream) }
    var result = [String]()
    var inspected = 0
    while true {
      errno = 0
      guard let entry = readdir(stream) else {
        try check(errno == 0, "Read directory")
        break
      }
      let name = withUnsafePointer(to: &entry.pointee.d_name) {
        $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: dirent().d_name))
        { String(validatingUTF8: $0) }
      }
      if name == "." || name == ".." { continue }
      guard inspected < limit else {
        if partial { return (result.sorted(), inspected, true) }
        throw HubError("Directory exceeds the entry limit.")
      }
      inspected += 1
      guard let name else {
        if partial { continue }
        throw HubError("A filename is not valid UTF-8.")
      }
      if partial && (try? component(name)) == nil { continue }
      try component(name)
      result.append(name)
    }
    return (result.sorted(), inspected, false)
  }

  /// Valid entry names split into folders and everything else, using the type
  /// the directory entry carries, so a large tree can be walked without
  /// inspecting every file. Links are never counted as folders.
  package func kinds(limit: Int) throws -> (
    folders: [String], others: [String], inspected: Int, truncated: Bool
  ) {
    let copy = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    try check(copy >= 0, "List directory")
    guard let stream = fdopendir(copy) else {
      close(copy)
      throw HubError("Cannot list directory.")
    }
    defer { closedir(stream) }
    var folders = [String]()
    var others = [String]()
    var inspected = 0
    while true {
      errno = 0
      guard let entry = readdir(stream) else {
        try check(errno == 0, "Read directory")
        break
      }
      let name = withUnsafePointer(to: &entry.pointee.d_name) {
        $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: dirent().d_name))
        { String(validatingUTF8: $0) }
      }
      if name == "." || name == ".." { continue }
      guard inspected < limit else { return (folders, others, inspected, true) }
      inspected += 1
      guard let name, (try? component(name)) != nil else { continue }
      var type = Int(entry.pointee.d_type)
      if type == Int(DT_UNKNOWN), let found = try? info(name) {
        type = (Int(found.st_mode) & 0o170000) == 0o040000 ? Int(DT_DIR) : Int(DT_REG)
      }
      if type == Int(DT_DIR) { folders.append(name) } else { others.append(name) }
    }
    return (folders.sorted(), others.sorted(), inspected, false)
  }

  /// Reads at most `limit` bytes of a regular file without following a link.
  package func head(_ name: String, limit: Int) throws -> (data: Data, size: Int) {
    try component(name)
    let descriptor = openat(fd, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
    try check(descriptor >= 0, "Read \(name)")
    defer { close(descriptor) }
    var st = stat()
    try check(fstat(descriptor, &st) == 0, "Inspect \(name)")
    guard st.st_mode & 0o170000 == 0o100000 else { throw HubError("\(name) isn't a regular file.") }
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 65536)
    while result.count < limit {
      let count = read(descriptor, &buffer, min(buffer.count, limit - result.count))
      if count < 0 && errno == EINTR { continue }
      try check(count >= 0, "Read \(name)")
      if count == 0 { break }
      result.append(contentsOf: buffer.prefix(count))
    }
    return (result, Int(st.st_size))
  }

  package func flush() throws { try check(fsync(fd) == 0, "Flush directory") }
}
