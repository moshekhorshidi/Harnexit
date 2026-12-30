import Foundation

/// Compares this build with the latest published GitHub release. The request
/// carries no account, workspace or device information.
public struct UpdateCheck {
  public static let repository = "moshekhorshidi/Harnexit"
  public static let releasesPage = URL(string: "https://github.com/\(repository)/releases")!
  public static let documentation = URL(string: "https://moshekhorshidi.github.io/Harnexit/")!
  public static let contributing = URL(
    string: "https://github.com/\(repository)/blob/main/CONTRIBUTING.md")!

  public enum Status: Equatable, Sendable {
    case upToDate(latest: String)
    case available(version: String, page: URL, critical: Bool = false)

    public var launchNotice: Status? {
      if case .available(_, _, true) = self { return self }
      return nil
    }
    case noRelease
    case failed(String)
  }

  let session: URLSession
  public init(configuration: URLSessionConfiguration = .ephemeral) {
    configuration.timeoutIntervalForRequest = 15
    configuration.httpAdditionalHeaders = ["User-Agent": "Harnexit"]
    session = URLSession(configuration: configuration)
  }

  public func check(current: String) async -> Status {
    var request = URLRequest(
      url: URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!)
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    do {
      let (data, response) = try await session.data(for: request)
      return Self.status(
        code: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data, current: current)
    } catch {
      return .failed("Couldn't reach GitHub. Check your connection, then try again.")
    }
  }

  static func status(code: Int, body: Data, current: String) -> Status {
    if code == 404 { return .noRelease }
    guard code == 200,
      let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
      let tag = json["tag_name"] as? String,
      let version = Self.parse(tag)
    else { return .failed("GitHub sent an answer Harnexit couldn't read (HTTP \(code)).") }
    let name = version.map(String.init).joined(separator: ".")
    // Only GitHub release pages of this repository are opened.
    var page = releasesPage
    if let link = json["html_url"] as? String,
      link.hasPrefix("https://github.com/\(repository)/releases/"), let url = URL(string: link)
    {
      page = url
    }
    guard let mine = parse(current), mine.lexicographicallyPrecedes(version) else {
      return .upToDate(latest: name)
    }
    // The threshold is the first fixed version. Later releases carry it forward
    // so users who skipped the fix still see the advisory.
    let notes = json["body"] as? String ?? ""
    let critical = notes.split(whereSeparator: { $0.isNewline }).contains { line in
      let prefix = "<!-- harnexit-critical-before: "
      let suffix = " -->"
      guard line.hasPrefix(prefix), line.hasSuffix(suffix) else { return false }
      let value = line.dropFirst(prefix.count).dropLast(suffix.count)
      guard value.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
        let fixed = parse(String(value))
      else { return false }
      return mine.lexicographicallyPrecedes(fixed) && !version.lexicographicallyPrecedes(fixed)
    }
    return .available(version: name, page: page, critical: critical)
  }

  /// "v1.2.3", "1.2" or "1.2.3-beta.1" become [1, 2, 3]. Prerelease labels are ignored.
  static func parse(_ text: String) -> [Int]? {
    let version = text.first == "v" || text.first == "V" ? text.dropFirst() : text[...]
    let core = version.prefix { $0 != "-" }
    let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
    guard (1...4).contains(parts.count), parts.allSatisfy({ $0 != nil }) else { return nil }
    return parts.map { $0! } + Array(repeating: 0, count: 3 - min(parts.count, 3))
  }
}
