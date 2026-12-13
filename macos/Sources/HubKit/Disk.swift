import Foundation
import CryptoKit
import Darwin

public struct HubError: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    public var errorDescription: String? { reason }
}

func check(_ success: Bool, _ action: String) throws {
    if !success { throw HubError("\(action): \(String(cString: strerror(errno)))") }
}

func component(_ name: String) throws {
    guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
          !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
          name.utf8.count <= 255 else { throw HubError("Invalid file name.") }
}

final class Directory {
    let fd: Int32
    init(fd: Int32) { self.fd = fd }
    convenience init(home: URL) throws {
        let descriptor = open(home.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        try check(descriptor >= 0, "Open selected folder")
        self.init(fd: descriptor)
    }
    deinit { close(fd) }

    func child(_ name: String, create: Bool = false) throws -> Directory {
        try component(name)
        if create {
            if mkdirat(fd, name, 0o700) == 0 { try flush() }
            else if errno != EEXIST { try check(false, "Create directory \(name)") }
        }
        let descriptor = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        try check(descriptor >= 0, "Open directory \(name)")
        return Directory(fd: descriptor)
    }

    func info(_ name: String) throws -> stat? {
        try component(name)
        var result = stat()
        if fstatat(fd, name, &result, AT_SYMLINK_NOFOLLOW) == 0 { return result }
        if errno == ENOENT { return nil }
        try check(false, "Inspect \(name)")
        return nil
    }

    func names(limit: Int) throws -> [String] {
        let copy = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        try check(copy >= 0, "List directory")
        guard let stream = fdopendir(copy) else { close(copy); throw HubError("Cannot list directory.") }
        defer { closedir(stream) }
        var result = [String]()
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                try check(errno == 0, "Read directory")
                break
            }
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(validatingUTF8: $0) }
            }
            guard let name else { throw HubError("A filename is not valid UTF-8.") }
            if name == "." || name == ".." { continue }
            try component(name)
            guard result.count < limit else { throw HubError("Directory exceeds the entry limit.") }
            result.append(name)
        }
        return result.sorted()
    }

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
        var result = Data(), buffer = [UInt8](repeating: 0, count: 65536)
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

    func writeNew(_ name: String, _ data: Data, executable: Bool = false) throws {
        try component(name)
        let descriptor = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, executable ? 0o700 : 0o600)
        try check(descriptor >= 0, "Create \(name)")
        defer { close(descriptor) }
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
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
    func flush() throws { try check(fsync(fd) == 0, "Flush directory") }
}

struct Entry {
    let path: String
    let data: Data?
    let executable: Bool
}

struct BundleData {
    static let byteLimit = 16 * 1024 * 1024
    var entries: [Entry]
    init(_ root: Directory) throws {
        var files = [Entry](), bytes = 0
        func walk(_ dir: Directory, _ prefix: String, _ depth: Int) throws {
            guard depth <= 12 else { throw HubError("Bundle is nested too deeply.") }
            for name in try dir.names(limit: 512) {
                let path = prefix + name
                guard files.count < 512, name != ".git" else { throw HubError("Bundle contains repository data or too many entries.") }
                let type = try dir.info(name)?.st_mode
                switch type.map({ $0 & S_IFMT }) {
                case S_IFDIR:
                    files.append(Entry(path: path, data: nil, executable: false))
                    try walk(dir.child(name), path + "/", depth + 1)
                case S_IFREG:
                    let (data, executable) = try dir.readFile(name, limit: min(4 * 1024 * 1024, Self.byteLimit - bytes))
                    bytes += data.count
                    files.append(Entry(path: path, data: data, executable: executable))
                default: throw HubError("Linked or special file in bundle: \(path)")
                }
            }
        }
        try walk(root, "", 0)
        guard files.contains(where: { $0.path == "SKILL.md" && $0.data != nil }) else { throw HubError("SKILL.md is missing.") }
        guard Set(files.map(\.path)).count == files.count else { throw HubError("The bundle contains equivalent filenames.") }
        entries = files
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
            if let data = item.data { try parent.writeNew(parts.last!, data, executable: item.executable) }
            else { _ = try parent.child(parts.last!, create: true) }
            try parent.flush()
        }
        try root.flush()
    }
}
