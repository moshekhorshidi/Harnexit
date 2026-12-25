import AppKit
import HarnexitKit
import SwiftUI

enum AppInfo {
  static var version: String {
    Bundle.main.infoDictionary?["HarnexitVersion"] as? String ?? HarnexitVersion.current
  }
  static var build: String? { Bundle.main.infoDictionary?["CFBundleVersion"] as? String }
  /// Update checks run only in the installed app, never in tests or previews.
  static var isInstalledApp: Bool { Bundle.main.bundleURL.pathExtension == "app" }
  static let automaticUpdatesKey = "updates.automatic"
}

/// One row of the Home overview: a sidebar destination with a short summary.
struct HomeEntry: Identifiable {
  let section: SectionID
  let title: String
  let icon: String
  let summary: String
  var id: String { title }

  static let welcome = [
    HomeEntry(
      section: .home, title: "Open a workspace…", icon: "folder",
      summary: "Choose a project folder or drop it here. Git Sync is optional."),
    HomeEntry(
      section: .doctor, title: "Run Workspace Doctor…", icon: SectionID.doctor.icon,
      summary: "Choose a folder to check for duplicate skills and configuration errors."),
    HomeEntry(
      section: .search, title: "Find and edit a file…", icon: SectionID.search.icon,
      summary: "Choose a folder, then search for an agent file by name or path."),
  ]

  static let agentSetup = [
    HomeEntry(
      section: .harnesses, title: "Harnesses", icon: SectionID.harnesses.icon,
      summary: "See what each tool loads"),
    HomeEntry(
      section: .context(.instructions), title: "Context", icon: "list.bullet.rectangle",
      summary: "Compare instructions, rules, and more"),
    HomeEntry(
      section: .library, title: "Skill library", icon: SectionID.library.icon,
      summary: "Manage and reuse skills"),
  ]
  static let workspaceTools = [
    HomeEntry(
      section: .doctor, title: "Workspace Doctor", icon: "stethoscope",
      summary: "Check files and verify a backup"),
    HomeEntry(
      section: .projects, title: "Projects", icon: SectionID.projects.icon,
      summary: "Group skills and sync them together"),
    HomeEntry(
      section: .mcp, title: "MCP servers", icon: SectionID.mcp.icon,
      summary: "Configure and test servers"),
    HomeEntry(
      section: .repo, title: "Harnexit Git Sync", icon: SectionID.repo.icon,
      summary: "Share agent files through Git"),
    HomeEntry(
      section: .trash, title: "Trash and backups", icon: SectionID.trash.icon,
      summary: "Restore previous versions"),
  ]
}

struct AppIconImage: View {
  var size: CGFloat
  var body: some View {
    Image(nsImage: NSApp?.applicationIconImage ?? NSImage())
      .resizable().interpolation(.high).frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

struct HomeView: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  @Environment(\.openURL) var openURL
  @Binding var section: SectionID?
  var open: () -> Void

  var body: some View {
    if model.home == nil { welcome } else { overview }
  }

  var welcome: some View {
    WelcomeLayout(
      icon: "square.stack.3d.up", title: "Your coding agents in one place",
      detail: "Choose what to do first. Harnexit keeps a local library in the folder you open."
    ) {
      VStack(spacing: 0) {
        ForEach(HomeEntry.welcome) { entry in
          if entry.section != .home { Divider().padding(.horizontal, 12) }
          HomeRow(entry: entry, count: nil, welcomeAction: true) {
            if entry.section == .home {
              open()
            } else if let url = folder(
              title: entry.section == .doctor ? "Scan folder" : "Search folder")
            {
              section = entry.section
              model.open(url)
            }
          }
        }
      }
      .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
      .overlay(
        RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border).allowsHitTesting(false)
      )
      .clipShape(RoundedRectangle(cornerRadius: 12))
      ActionRow {
        Button("Try demo workspace") { model.tryDemo() }
        Button("Use home folder") { model.open(FileManager.default.homeDirectoryForCurrentUser) }
      }
    }.disabled(model.busy)
  }

  var overview: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        header
        workspaceFolder.padding(.top, 20)
        group("Agent setup", HomeEntry.agentSetup).padding(.top, 22)
        group("Workspace tools", HomeEntry.workspaceTools).padding(.top, 20)
      }
      .padding(.horizontal, 28).padding(.vertical, 22)
      .frame(maxWidth: 980, alignment: .leading)
    }
  }

  var header: some View {
    HStack(alignment: .top, spacing: 16) {
      AppIconImage(size: 56 * display.textScale)
      VStack(alignment: .leading, spacing: 2) {
        Text("Harnexit")
          .font(
            .system(
              size: (34 * display.textScale).rounded(),
              weight: display.boldText ? .heavy : .bold)
          )
          .accessibilityAddTraits(.isHeader)
        Text("See what your coding agents load and keep their setup consistent.")
          .scaledFont(.title3).foregroundStyle(Palette.detail)
      }
      Spacer(minLength: 16)
      VStack(alignment: .trailing, spacing: 7) {
        AboutLinks()
        HStack(spacing: 6) {
          Text("Version " + AppInfo.version)
          UpdateStatusView(style: .caption, compact: true)
        }
        .scaledFont(.caption).foregroundStyle(Palette.detail).fixedSize()
      }
    }
  }

  @ViewBuilder var workspaceFolder: some View {
    if let home = model.home {
      HStack(spacing: 12) {
        Image(systemName: "folder").scaledFont(.title3).foregroundStyle(Palette.accent)
        Text(ContextShare.userScope(home) ? "Home folder" : "Project folder")
          .scaledFont(.headline).fixedSize()
        Text((home.path as NSString).abbreviatingWithTildeInPath)
          .font(display.pathFont).lineLimit(1).truncationMode(.middle)
          .padding(.horizontal, 8).padding(.vertical, 3)
          .background(Palette.control, in: RoundedRectangle(cornerRadius: 6))
          .help(home.path).textSelection(.enabled)
        if let repo = model.repo {
          if let branch = repo.branch {
            Label(branch, systemImage: "arrow.triangle.branch").font(display.pathFont)
              .lineLimit(1).foregroundStyle(Palette.detail).help("Current Git branch")
          }
          if !repo.incoming.isEmpty {
            Button {
              section = .repo
            } label: {
              Text(plural(repo.incoming.count, "team update")).scaledFont(.caption)
            }.buttonStyle(HarnexitButtonStyle(primary: true, compact: true)).fixedSize()
              .help("Agent files the team changed. Open Harnexit Git Sync to review and pull them.")
          }
        }
        Spacer(minLength: 12)
        ReviewPromise()
        Button("Change folder…") { open() }.fixedSize()
      }
      .padding(.horizontal, 16).padding(.vertical, 12)
      .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
      .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border))
    }
  }

  func group(_ title: String, _ entries: [HomeEntry]) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title).scaledFont(.title2, weight: .bold).accessibilityAddTraits(.isHeader)
      VStack(spacing: 0) {
        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
          if index > 0 { Divider() }
          HomeRow(entry: entry, count: count(entry.section)) { section = target(entry) }
        }
      }
      .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
      .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border))
      .clipShape(RoundedRectangle(cornerRadius: 12))
    }
  }

  /// Context opens the first kind with items, so the first screen isn't empty.
  func target(_ entry: HomeEntry) -> SectionID {
    guard case .context = entry.section else { return entry.section }
    let kinds = Set(model.context?.items.map(\.kind) ?? [])
    return .context(ContextKind.allCases.first(where: kinds.contains) ?? .instructions)
  }

  func count(_ section: SectionID) -> String? {
    switch section {
    case .harnesses:
      return plural(model.installations.filter(\.present).count, "tool") + " found"
    case .context: return model.context.map { plural($0.items.count, "item") }
    case .library: return model.library.map { plural($0.assets.count, "skill") }
    case .projects: return model.library.map { plural($0.profiles.count, "project") }
    case .repo:
      if model.repoProblem == Model.gitSyncOffMessage { return "Git Sync off" }
      guard let repo = model.repo else { return model.repoProblem == nil ? nil : "Git problem" }
      if !repo.incoming.isEmpty { return plural(repo.incoming.count, "team update") }
      if !repo.shareable.isEmpty { return "\(repo.shareable.count) to share" }
      return repo.branch ?? "Connected"
    case .trash:
      let count = model.library?.trash?.count ?? 0
      return count == 0 ? nil : "\(count) in Trash"
    default: return nil
    }
  }
}

struct HomeRow: View {
  @Environment(\.display) var display
  let entry: HomeEntry
  let count: String?
  var welcomeAction = false
  let action: () -> Void
  @ViewState private var hovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 12) {
        Image(systemName: entry.icon).scaledFont(.title3).foregroundStyle(Palette.accent)
          .frame(width: 34 * display.textScale, height: 34 * display.textScale)
          .background(Palette.control, in: RoundedRectangle(cornerRadius: 8))
        VStack(alignment: .leading, spacing: 1) {
          Text(entry.title).scaledFont(.headline)
          Text(entry.summary).scaledFont(.callout).foregroundStyle(Palette.detail).fixedSize(
            horizontal: false, vertical: true)
        }
        Spacer(minLength: 12)
        if let count {
          Text(count).scaledFont(.callout).foregroundStyle(Palette.detail).monospacedDigit()
        }
        Image(systemName: "chevron.right").scaledFont(.callout, weight: .semibold)
          .foregroundStyle(Palette.detail)
      }
      .padding(.horizontal, welcomeAction ? 16 : 12).padding(.vertical, welcomeAction ? 14 : 7)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(hovered ? Palette.control.opacity(0.45) : Color.clear)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain).textSelection(.disabled)
    .onHover { hovered = $0 }
    .help(welcomeAction ? entry.summary : "Show " + entry.title)
    .accessibilityLabel(entry.title + (count.map { ", " + $0 } ?? ""))
    .accessibilityHint(entry.summary)
  }
}

/// Harnexit's promise for the open folder, as an icon. Hover to read it.
struct ReviewPromise: View {
  static let text =
    "Harnexit shows every change for review before it writes to this folder, and keeps the previous version."
  @ViewState private var shown = false

  var body: some View {
    Image(systemName: "checkmark.shield").scaledFont(.title3).foregroundStyle(Palette.accent)
      .padding(4).contentShape(Rectangle())
      .onHover { shown = $0 }
      .popover(isPresented: $shown, arrowEdge: .bottom) {
        Text(Self.text).scaledFont(.callout).frame(width: 260, alignment: .leading)
          .padding(12)
      }
      .accessibilityElement().accessibilityLabel("Reviewed changes")
      .accessibilityValue(Self.text)
  }
}

struct UpdateStatusView: View {
  @EnvironmentObject var model: Model
  @Environment(\.openURL) var openURL
  var style: Font.TextStyle = .callout
  /// Shorter wording and small buttons, for Home.
  var compact = false

  var body: some View {
    HStack(spacing: compact ? 6 : 8) {
      if model.checkingForUpdates {
        ProgressView().controlSize(.small)
        Text(compact ? "Checking…" : "Checking for updates…").foregroundStyle(Palette.detail)
      } else {
        switch model.update {
        case .upToDate:
          Label("Up to date", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .available(let version, let page):
          Label(
            compact ? "\(version) available" : "Version \(version) is available",
            systemImage: "arrow.down.circle.fill"
          )
          .foregroundStyle(Palette.accent)
          button("Download") { openURL(page) }
        case .noRelease:
          // Home stays quiet until there is a release to compare with.
          if !compact { Text("No public release yet").foregroundStyle(Palette.detail) }
        case .failed(let message):
          Label(compact ? "Update check failed" : message, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.orange).lineLimit(1).help(message)
          button("Try again") { model.checkForUpdates() }
        case nil:
          button("Check for updates") { model.checkForUpdates() }
        }
      }
    }.scaledFont(style)
  }

  @ViewBuilder func button(_ title: String, action: @escaping () -> Void) -> some View {
    if compact {
      Button(title, action: action).buttonStyle(HarnexitButtonStyle(compact: true))
    } else {
      Button(title, action: action)
    }
  }
}

func plural(_ count: Int, _ noun: String) -> String {
  "\(count) \(noun)\(count == 1 ? "" : "s")"
}

struct WorkspaceStart: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  let destination: SectionID
  let prompt: String
  let open: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if destination == .home {
        AppIconImage(size: 72 * display.textScale)
      } else {
        Image(systemName: destination.icon).scaledFont(.largeTitle).foregroundStyle(Palette.accent)
          .accessibilityHidden(true)
      }
      Text(destination == .home ? "Open your agent workspace" : destination.title).scaledFont(
        .largeTitle, weight: .bold)
      Text(prompt).foregroundStyle(Palette.detail)
      ActionRow {
        Button {
          model.open(FileManager.default.homeDirectoryForCurrentUser)
        } label: {
          Text("Use my home folder").scaledFont(.body)
        }.buttonStyle(HarnexitButtonStyle(primary: true))
        Button("Choose folder…") { open() }
      }
    }.padding(40).frame(maxWidth: 620, maxHeight: .infinity, alignment: .leading)
  }
}
