import CoreServices
import Darwin
import Foundation
import HarnexitKit

/// One stream per open workspace, including directories created after launch.
final class WorkspaceMonitor {
  private let stream: FSEventStreamRef
  private final class Handler {
    let root: String
    /// Whether instruction files in subfolders count, which they don't in a home folder.
    let nested: Bool
    let notify: @Sendable (Bool) -> Void
    init(_ root: String, nested: Bool, _ notify: @escaping @Sendable (Bool) -> Void) {
      self.root = root
      self.nested = nested
      self.notify = notify
    }
  }
  private static let skills = SkillRoot.allCases.map { $0.rawValue + "/skills" }
  private static let paths = Set(
    ContextSource.all.map {
      String($0.path.prefix { $0 != "*" }).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
      + skills
      + [
        ".mcp.json", ".github/mcp.json", ".agents/mcp_config.json", ".pi/mcp.json",
        ".codex/config.toml", ".cursor/mcp.json", "opencode.json", "opencode.jsonc",
        ".harnexit/library.json", ".harnex/library.json", ".harness-hub/library.json", ".git/HEAD",
        ".git/index", ".git/refs/heads",
      ])
  private static let roots = Set(paths.map { $0.prefix { $0 != "/" } })
  static func relevant(_ path: String, nested: Bool = true) -> Bool {
    if path.hasPrefix(".claude/projects/") {
      let parts = path.split(separator: "/")
      if parts.count <= 3 { return true }
      guard parts[3] == "memory", parts.count <= 6 else { return false }
      return parts.count == 4 || path.lowercased().hasSuffix(".md")
        || (parts.count == 5 && !parts[4].contains("."))
    }
    // Instruction files count in any visible subfolder of a project.
    if nested, let name = path.split(separator: "/").last,
      ContextSource.nestedNames.contains(String(name)),
      !path.split(separator: "/").contains(where: {
        $0.hasPrefix(".") || ContextSource.skippedFolders.contains(String($0))
      })
    {
      return true
    }
    guard roots.contains(path.prefix { $0 != "/" }) else { return false }
    return paths.contains(path)
      || paths.contains { path.hasPrefix($0 + "/") || $0.hasPrefix(path + "/") }
  }
  init?(_ url: URL, notify: @escaping @Sendable (Bool) -> Void) {
    // Foundation may shorten /private/var to /var, unlike FSEvents.
    guard let canonical = realpath(url.path, nil) else { return nil }
    defer { free(canonical) }
    let root = String(cString: canonical)
    let home = realpath(FileManager.default.homeDirectoryForCurrentUser.path, nil)
    defer { free(home) }
    let handler = Handler(root, nested: home.map { String(cString: $0) } != root, notify)
    var context = FSEventStreamContext(
      version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
      retain: { pointer in
        _ = Unmanaged<Handler>.fromOpaque(pointer!).retain()
        return pointer
      },
      release: { pointer in Unmanaged<Handler>.fromOpaque(pointer!).release() },
      copyDescription: nil)
    let flags =
      kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
      | kFSEventStreamCreateFlagIgnoreSelf | kFSEventStreamCreateFlagWatchRoot
    let created = withExtendedLifetime(handler) {
      FSEventStreamCreate(
        nil,
        { _, info, count, raw, flags, _ in
          guard let info else { return }
          let handler = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
          let paths = Unmanaged<NSArray>.fromOpaque(raw).takeUnretainedValue()
          var changed = false
          let prefix = handler.root == "/" ? "/" : handler.root + "/"
          for i in 0..<count {
            let lost =
              flags[i]
              & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)
              != 0
            if lost {
              handler.notify(true)
              return
            }
            guard let path = paths[i] as? String, path.hasPrefix(prefix) else { continue }
            let relative = String(path.dropFirst(prefix.count))
            guard WorkspaceMonitor.relevant(relative, nested: handler.nested) else { continue }
            if relative == ".git"
              || WorkspaceMonitor.skills.contains(where: {
                relative == $0 || relative.hasPrefix($0 + "/") || $0.hasPrefix(relative + "/")
              })
            {
              handler.notify(true)
              return
            }
            changed = true
          }
          if changed { handler.notify(false) }
        }, &context, [root] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25,
        UInt32(flags))
    }
    guard let created else { return nil }
    FSEventStreamSetDispatchQueue(created, DispatchQueue(label: "Harnexit.events", qos: .utility))
    guard FSEventStreamStart(created) else {
      FSEventStreamInvalidate(created)
      FSEventStreamRelease(created)
      return nil
    }
    stream = created
  }
  deinit {
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
  }
}
