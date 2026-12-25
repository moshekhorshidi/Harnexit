import AppKit
import HarnexitKit
import SwiftUI

@testable import HarnexitApp

struct PerfError: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

/// Opens workspaces through the app's model, as the Open Folder button does.
@MainActor enum Load {
  /// Opens `root` and waits until the model has published it. Git repositories
  /// open without Git Sync, so this measures reading the workspace alone.
  @discardableResult
  static func open(_ model: Model, _ root: URL, limit: Duration = .seconds(900)) async throws
    -> Double
  {
    let clock = ContinuousClock()
    let start = clock.now
    // The model ignores requests while busy, so wait for earlier work first.
    while model.busy || model.fetching {
      try await pause(start, limit)
    }
    let version = model.contextVersion
    model.error = nil
    model.open(root)
    if let request = model.trustRequest { model.openWithoutGit(request) }
    while model.contextVersion == version && model.error == nil {
      try await pause(start, limit)
    }
    if let error = model.error { throw PerfError(error) }
    return (clock.now - start).milliseconds
  }

  /// Reads the open workspace again, as Refresh does.
  @discardableResult
  static func refresh(_ model: Model) async throws -> Double {
    let clock = ContinuousClock()
    let start = clock.now
    let version = model.contextVersion
    model.refresh()
    while model.contextVersion == version && model.error == nil {
      try await pause(start, .seconds(900))
    }
    if let error = model.error { throw PerfError(error) }
    return (clock.now - start).milliseconds
  }

  private static func pause(_ start: ContinuousClock.Instant, _ limit: Duration) async throws {
    guard ContinuousClock.now - start < limit else {
      throw PerfError("The workspace didn't finish loading within \(limit).")
    }
    try await Task.sleep(for: .milliseconds(1))
  }
}

/// A window that shows the app's workspace view with the app's display settings.
@MainActor final class Screen {
  let window: NSWindow
  private(set) var host: NSView

  init(_ model: Model, section: SectionID = .home, size: NSSize = NSSize(width: 1440, height: 900))
  {
    window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    host = Self.view(model, section)
    window.contentView = host
  }

  private static func view(_ model: Model, _ section: SectionID) -> NSView {
    NSHostingView(
      rootView: Workspace(section: section).environmentObject(model)
        .frame(minWidth: 820, minHeight: 660).displaySettings())
  }

  /// Lays out and draws whatever changed, as the app does for each frame. The
  /// pool stands in for the run loop's, which a test process doesn't drain.
  func frame() {
    autoreleasepool {
      host.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
    }
  }

  /// Replaces the window's contents with `section`, built from scratch, and
  /// draws it. Returns the milliseconds until the first frame was drawn.
  @discardableResult
  func show(_ model: Model, _ section: SectionID) -> Double {
    autoreleasepool {
      timed {
        host = Self.view(model, section)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
      }.1
    }
  }

  func close() {
    window.contentView = nil
    window.close()
  }
}

extension SectionID {
  /// Every page that shows workspace data, in sidebar order.
  static var benchmarked: [SectionID] {
    [.home, .harnesses, .library, .projects, .mcp, .repo, .search, .trash]
      + ContextKind.allCases.map(SectionID.context)
  }

  var benchmarkName: String {
    if case .context(let kind) = self { return "context-" + kind.rawValue }
    return String(describing: self)
  }
}

/// One page of the workspace, as the window's detail area shows it, without
/// the sidebar. Mirrors the page switch in `Workspace`.
struct WorkspacePage: View {
  let section: SectionID
  var body: some View {
    switch section {
    case .home, .link: HomeView(section: .constant(section), open: {})
    case .team: TeamView()
    case .harnesses: HarnessesView()
    case .library: LibraryView(importSkill: {}, projects: {})
    case .projects: ProjectsView {}
    case .doctor: DoctorView()
    case .search: WorkspaceSearch(query: .constant(""), open: { _ in })
    case .mcp: MCPView()
    case .repo: RepoView(openClone: {})
    case .trash: TrashView()
    case .context(let kind): ContextView(kind: kind).id(kind)
    }
  }
}

/// A window that keeps its hosting view and swaps the page inside it, which is
/// what a tab switch does.
@MainActor final class PageScreen {
  let window: NSWindow
  let host: NSHostingView<AnyView>
  private let model: Model

  init(_ model: Model, size: NSSize = NSSize(width: 1220, height: 900)) {
    self.model = model
    window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    host = NSHostingView(rootView: Self.root(model, .home))
    window.contentView = host
    autoreleasepool {
      host.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
    }
  }

  private static func root(_ model: Model, _ section: SectionID) -> AnyView {
    AnyView(
      WorkspacePage(section: section).environmentObject(model)
        .frame(minWidth: 600, minHeight: 660).scaledControls().workspaceSurface()
        .displaySettings())
  }

  /// Switches to `section` and draws it. Returns the milliseconds until the
  /// new page's first frame.
  @discardableResult
  func show(_ section: SectionID) -> Double {
    autoreleasepool {
      timed {
        host.rootView = Self.root(model, section)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
      }.1
    }
  }

  /// Lays out and draws again, for work a page finishes after its first frame.
  func frame() {
    autoreleasepool {
      host.layoutSubtreeIfNeeded()
      window.displayIfNeeded()
    }
  }

  func close() {
    window.contentView = nil
    window.close()
  }
}
