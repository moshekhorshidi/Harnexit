import Foundation
import SkillInventory

/// Runs the system `git` for one folder. Arguments go straight to the process,
/// never through a shell. Git never asks for anything here: it signs in with
/// the user's SSH agent or credential helper, or fails with its own message.
public struct Git: Sendable {
  public let root: URL
  public init(root: URL) { self.root = root }

  static let executable = URL(fileURLWithPath: "/usr/bin/git")

  public struct Failure: LocalizedError {
    public let command: String
    public let output: String
    public var errorDescription: String? {
      if output.contains("active developer path") || output.contains("xcrun: error") {
        return
          "Harnexit needs Git. Install Apple's Command Line Tools with xcode-select --install, then try again."
      }
      let lines = output.split(separator: "\n").map {
        $0.trimmingCharacters(in: .whitespaces)
      }.filter { !$0.isEmpty && !$0.hasPrefix("hint:") }
      let text = lines.suffix(6).joined(separator: " ")
      return "git " + command + " failed" + (text.isEmpty ? "." : ": " + text)
    }
  }

  private final class Buffer: @unchecked Sendable {
    var data = Data()
  }

  /// Runs `git -C root <arguments>` and returns standard output.
  @discardableResult
  public func run(
    _ arguments: [String], timeout: TimeInterval = 60, environment extra: [String: String] = [:]
  ) throws -> Data {
    let process = Process()
    process.executableURL = Self.executable
    // Literal pathspecs: a file name is never read as a pattern.
    process.arguments = ["-C", root.path, "--literal-pathspecs"] + arguments
    var environment = ProcessInfo.processInfo.environment
    environment["GIT_TERMINAL_PROMPT"] = "0"
    environment["GCM_INTERACTIVE"] = "never"
    environment["GIT_OPTIONAL_LOCKS"] = "0"
    environment.merge(extra) { $1 }
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    let output = Pipe()
    let errors = Pipe()
    process.standardOutput = output
    process.standardError = errors
    let finished = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in finished.signal() }
    do { try process.run() } catch {
      throw Failure(command: arguments.first ?? "", output: "active developer path")
    }
    let out = Buffer()
    let err = Buffer()
    let reading = DispatchGroup()
    DispatchQueue.global().async(group: reading) {
      out.data = output.fileHandleForReading.readDataToEndOfFile()
    }
    DispatchQueue.global().async(group: reading) {
      err.data = errors.fileHandleForReading.readDataToEndOfFile()
    }
    if finished.wait(timeout: .now() + timeout) == .timedOut {
      process.terminate()
      _ = finished.wait(timeout: .now() + 5)
      throw Failure(
        command: arguments.first ?? "",
        output: "it didn't finish within \(Int(timeout)) seconds and was stopped.")
    }
    reading.wait()
    guard process.terminationStatus == 0 else {
      throw Failure(
        command: arguments.first ?? "", output: String(decoding: err.data, as: UTF8.self))
    }
    return out.data
  }

  func text(_ arguments: [String], timeout: TimeInterval = 60) throws -> String {
    String(decoding: try run(arguments, timeout: timeout), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// NUL-separated output, as from `-z`.
  func fields(_ arguments: [String]) throws -> [String] {
    try run(arguments).split(separator: 0, omittingEmptySubsequences: true).map {
      String(decoding: $0, as: UTF8.self)
    }
  }

  // MARK: Repository facts

  public func topLevel() throws -> URL {
    URL(fileURLWithPath: try text(["rev-parse", "--show-toplevel"]))
  }
  public var branch: String? { try? text(["symbolic-ref", "--quiet", "--short", "HEAD"]) }
  public var upstream: String? {
    try? text(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"])
  }
  public func remoteURL(_ name: String = "origin") -> String? {
    try? text(["remote", "get-url", name])
  }
  /// Commits on this branch that the upstream lacks, and the other way round.
  public var counts: (ahead: Int, behind: Int) {
    guard let line = try? text(["rev-list", "--left-right", "--count", "HEAD...@{u}"]) else {
      return (0, 0)
    }
    let numbers = line.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
    return numbers.count == 2 ? (numbers[0], numbers[1]) : (0, 0)
  }
  /// A file as it is at a revision, or nil if it isn't there.
  public func show(_ revision: String, _ path: String) -> String? {
    guard let data = try? run(["show", revision + ":" + path]) else { return nil }
    return String(data: data, encoding: .utf8)
  }
}
