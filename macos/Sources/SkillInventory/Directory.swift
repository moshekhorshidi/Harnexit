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
  init(fd: Int32) { self.fd = fd }
  package convenience init(home: URL) throws {
    let descriptor = open(home.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    try check(descriptor >= 0, "Open selected folder")
    self.init(fd: descriptor)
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

  package func names(limit: Int, skipUnusable: Bool = false) throws -> [String] {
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
      inspected += 1
      guard inspected <= limit + 2 else { throw HubError("Directory exceeds the entry limit.") }
      let name = withUnsafePointer(to: &entry.pointee.d_name) {
        $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: dirent().d_name))
        { String(validatingUTF8: $0) }
      }
      guard let name else {
        if skipUnusable { continue }
        throw HubError("A filename is not valid UTF-8.")
      }
      if name == "." || name == ".." { continue }
      if skipUnusable && (try? component(name)) == nil { continue }
      try component(name)
      guard result.count < limit else { throw HubError("Directory exceeds the entry limit.") }
      result.append(name)
    }
    return result.sorted()
  }

  package func flush() throws { try check(fsync(fd) == 0, "Flush directory") }
}
