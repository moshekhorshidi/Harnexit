import AppKit
import HarnexitKit
import SwiftUI

extension TeamRepo.Status {
  var shareBlocker: String? {
    if !hasCommit { return "Create the first commit in Git before sharing." }
    if remote == nil { return "Add a Git remote before sharing." }
    if files.contains(where: { $0.state == .conflicted }) {
      return "Resolve conflicts in your Git app before sharing."
    }
    if shareable.isEmpty { return "No local agent file changes to share." }
    return nil
  }
}

extension TeamRepo.State {
  var icon: String {
    switch self {
    case .changed: return "pencil.circle"
    case .added, .new: return "doc"
    case .deleted: return "minus.circle"
    case .conflicted: return "exclamationmark.triangle"
    case .shared: return "checkmark.circle"
    case .personal: return "person.crop.circle"
    }
  }
  var explanation: String {
    switch self {
    case .changed: return "Edited here and not shared with the team yet."
    case .added: return "Added to Git here and not shared with the team yet."
    case .new: return "Not in Git yet. Share it to add it for the team."
    case .deleted: return "Deleted here. Sharing removes it for the team."
    case .conflicted:
      return "Git has a merge conflict in this file. Resolve it in your editor or Git app."
    case .shared: return "The same as the last commit."
    case .personal: return "Only for you. Harnexit never shares it."
    }
  }
}

/// Harnexit Git Sync: the agent files in the open clone, what changed here, what the
/// team changed, and sharing a change for a pull request.
struct RepoView: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  var openClone: () -> Void
  @ViewState var selection: String?

  var body: some View {
    if let repo = model.repo { content(repo) } else { connect }
  }

  @ViewState var search = ""
  @ViewState var confirmPull = false

  var connect: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        HStack(alignment: .top, spacing: 16) {
          AppIconImage(size: 56 * display.textScale)
          VStack(alignment: .leading, spacing: 2) {
            Text("Harnexit Git Sync").font(
              .system(
                size: (34 * display.textScale).rounded(), weight: display.boldText ? .heavy : .bold)
            ).accessibilityAddTraits(.isHeader)
            Text("Review team updates and share your agent files through Git.").scaledFont(.title3)
              .foregroundStyle(Palette.detail)
          }
        }
        if let problem = model.repoProblem {
          warning(problem)
          if let home = model.home, TeamRepo.isRepository(home) {
            Button("Enable Git Sync…") { model.openClone(home) }
          }
        }
        launcherGroup("Get started") {
          launcherRow(
            "Open repository", icon: "folder",
            summary:
              "Choose a Git folder on this Mac to review incoming updates and local changes.",
            action: openClone)
          Divider()
          launcherRow(
            "Clone from URL", icon: "arrow.down.circle",
            summary: "Download a local copy of a repository using its Git address."
          ) { model.cloning = true }
          Divider()
          launcherRow(
            "Share your changes", icon: "arrow.up.circle",
            summary: "Choose a local repository and review the files to share on a new branch."
          ) {
            if let url = folder(title: "Choose a repository to review for sharing") {
              model.openClone(url, reviewShare: true)
            }
          }
        }
        if !model.repos.isEmpty {
          launcherGroup("Recent repositories") {
            ForEach(model.repos, id: \.self) { path in
              if path != model.repos.first { Divider() }
              let url = URL(fileURLWithPath: path)
              HStack {
                launcherRow(
                  url.lastPathComponent, icon: "arrow.triangle.branch",
                  summary: (path as NSString).abbreviatingWithTildeInPath
                ) {
                  model.openClone(url)
                }.contextMenu {
                  Button("Remove from Recents") { model.forget(path) }
                }
                Button {
                  model.forget(path)
                } label: {
                  Label("Remove", systemImage: "minus.circle")
                }
                .accessibilityLabel("Remove " + url.lastPathComponent + " from Recents")
                .help("Remove from Recents. The repository stays on disk.").padding(.trailing, 12)
              }
            }
          }
        }
      }.padding(.horizontal, 28).padding(.vertical, 22).frame(maxWidth: 980, alignment: .leading)
    }
  }

  func launcherGroup<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title).scaledFont(.title2, weight: .bold).accessibilityAddTraits(.isHeader)
      VStack(spacing: 0, content: rows)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
  }
  func launcherRow(_ title: String, icon: String, summary: String, action: @escaping () -> Void)
    -> some View
  {
    HomeRow(
      entry: HomeEntry(section: .repo, title: title, icon: icon, summary: summary), count: nil,
      action: action)
  }
  func warning(_ text: String) -> some View {
    Label(text, systemImage: "exclamationmark.triangle").scaledFont(.callout)
      .foregroundStyle(Palette.warningInk).padding(12).frame(
        maxWidth: .infinity, alignment: .leading
      )
      .background(Palette.warning, in: RoundedRectangle(cornerRadius: 10))
  }
  func content(_ repo: TeamRepo.Status) -> some View {
    let filtered = repo.files.filter {
      search.isEmpty || $0.path.matchesSearch(search)
    }
    let incoming = repo.incoming.filter {
      search.isEmpty || $0.path.matchesSearch(search)
    }
    let changed = filtered.filter { $0.state.shareable || $0.state == .conflicted }
    let shared = filtered.filter { $0.state == .shared }
    let personal = filtered.filter { $0.state == .personal }
    let ids =
      incoming.map { "in:" + $0.path } + (changed + shared + personal).map { "file:" + $0.path }
    return GeometryReader { bounds in
      HStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 12) {
          Button {
            selection = nil
            search = ""
          } label: {
            Label("Sync overview", systemImage: "arrow.triangle.2.circlepath").frame(
              maxWidth: .infinity)
          }.buttonStyle(HarnexitButtonStyle(primary: selection == nil))
          TextField("Find a file", text: $search).workspaceField()
          WorkspaceChoices(ids: ids, selection: $selection) {
            if !incoming.isEmpty {
              Section {
                ForEach(incoming) { change in
                  row(
                    change.path, change.labels, state: change.kind.rawValue,
                    icon: "arrow.down.circle", id: "in:" + change.path
                  ).id("in:" + change.path)
                }
              } header: {
                header("Incoming updates · \(incoming.count)")
              }
            }
            section(
              "Your changes", changed)
            section("Shared files", shared)
            section("Personal files", personal)
          }
          .overlay {
            if incoming.isEmpty && filtered.isEmpty {
              Text(search.isEmpty ? "No agent files yet" : "No matching files").foregroundStyle(
                Palette.detail)
            }
          }
          .onCopyCommand {
            guard let selection else { return [] }
            return [
              NSItemProvider(object: String(selection.drop { $0 != ":" }.dropFirst()) as NSString)
            ]
          }
        }.padding(16).frame(
          maxWidth: min(325, max(195, bounds.size.width * 0.36)), maxHeight: .infinity,
          alignment: .top
        ).background(Palette.surface)
        Divider()
        Group {
          if let selection,
            let change = repo.incoming.first(where: { "in:" + $0.path == selection })
          {
            RepoDetail(
              path: change.path, labels: change.labels, incoming: true,
              explanation:
                "\(change.kind.rawValue) on the team’s branch. Return to Sync overview to pull the updates."
            ).id(selection)
          } else if let selection,
            let file = repo.files.first(where: { "file:" + $0.path == selection })
          {
            RepoDetail(
              path: file.path, labels: file.labels, incoming: false,
              explanation: file.state.explanation, state: file.state
            ).id(selection)
          } else {
            overview(repo)
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }.onChange(of: model.home) { _, _ in
      selection = nil
      search = ""
    }
    .onChange(of: search) { _, query in
      if let selection, !query.isEmpty,
        !String(selection.drop(while: { $0 != ":" })).matchesSearch(query)
      {
        self.selection = nil
      }
    }
    .onChange(of: repo.files) { _, files in
      if let selection, selection.hasPrefix("file:"),
        !files.contains(where: { "file:" + $0.path == selection })
      {
        self.selection = nil
      }
    }
    .onChange(of: repo.incoming) { _, changes in
      if let selection, selection.hasPrefix("in:"),
        !changes.contains(where: { "in:" + $0.path == selection })
      {
        self.selection = nil
      }
    }
    .confirmationDialog("Pull updates into " + repo.name + "?", isPresented: $confirmPull) {
      Button("Pull updates") { model.pullTeam() }
    } message: {
      Text(
        "Git will update the entire branch, including files outside Harnexit. If a merge is needed or your edits would be overwritten, the pull stops."
      )
    }
  }
  func overview(_ repo: TeamRepo.Status) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        Text(repo.name).scaledFont(.largeTitle, weight: .bold).lineLimit(1).minimumScaleFactor(0.65)
          .truncationMode(.middle).help(repo.name)
        Label(repo.branch ?? "No branch checked out", systemImage: "arrow.triangle.branch")
          .scaledFont(.headline)
        if let remote = repo.remoteLabel {
          Text(remote).font(display.pathFont).foregroundStyle(Palette.detail).textSelection(
            .enabled)
        }
        if let problem = model.repoProblem { warning(problem) }
        if !repo.hasCommit {
          warning(
            "Create your first commit in Git to enable comparisons and sharing. You can still read and edit new files here."
          )
        }
        if !repo.pushDestinations.isEmpty {
          Text("Push to " + repo.pushDestinations.joined(separator: ", ")).scaledFont(.callout)
        }
        if repo.remote == nil {
          warning(
            "This repository is local. Add a remote in your Git app to check for updates and share changes."
          )
        }
        if repo.onShareBranch {
          VStack(alignment: .leading, spacing: 10) {
            Label("Review branch", systemImage: "arrow.triangle.pull").scaledFont(.headline)
            if let main = repo.defaultBranch {
              Text(
                "After your pull request is merged, switch back to " + main + " and pull updates.")
            }
            ActionRow {
              if repo.upstream == nil || repo.ahead > 0 {
                Button("Push branch") { model.pushTeam() }.disabled(
                  repo.remote == nil || !repo.hasCommit)
              }
              if let main = repo.defaultBranch {
                Button("Back to " + main) { model.switchBranch(to: main) }
              }
            }
          }.flowPanel()
        }
        if repo.behind == 0 && !repo.shareable.isEmpty {
          changes(repo)
          if repo.remote != nil { updates(repo) }
        } else {
          if repo.remote != nil { updates(repo) }
          changes(repo)
        }
        VStack(alignment: .leading, spacing: 10) {
          Label("Repository files", systemImage: "folder").scaledFont(.headline)
          let shared = repo.files.filter { $0.state == .shared }.count
          let personal = repo.files.filter { $0.state == .personal }.count
          Text("\(plural(shared,"shared file")) · \(plural(personal,"personal file"))").scaledFont(
            .body)
          Text(
            repo.files.isEmpty
              ? "Add instructions, skills or settings to this folder to see them here."
              : "Select a file to see which harnesses use it. Harnexit excludes personal files from sharing."
          ).scaledFont(.callout).foregroundStyle(Palette.detail)
        }.flowPanel()
      }.padding(24).frame(maxWidth: 860, alignment: .leading).frame(
        maxWidth: .infinity, alignment: .leading)
    }
  }

  func updates(_ repo: TeamRepo.Status) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Incoming updates", systemImage: "arrow.down.circle").scaledFont(.headline)
      if let upstream = repo.upstream {
        if repo.behind > 0 {
          Text(
            "\(plural(repo.behind,"commit")) to pull from \(upstream) · \(plural(repo.incoming.count,"agent file")) changed"
          )
          if repo.ahead > 0 {
            warning("Both branches have new commits. Merge them in your Git app before pulling.")
          } else {
            Text("Pull updates the entire branch, including files outside this list.").scaledFont(
              .callout
            ).foregroundStyle(Palette.detail)
          }
          ForEach(repo.incoming.prefix(3)) { change in
            fileLink(change.path, change.kind.rawValue, incoming: true)
          }
        } else if repo.ahead == 0 {
          Label("Up to date with " + upstream, systemImage: "checkmark.circle").foregroundStyle(
            Palette.detail)
        }
        if repo.ahead > 0 {
          Text("\(plural(repo.ahead,"local commit")) ahead of " + upstream).scaledFont(.callout)
        }
      } else if repo.hasCommit {
        Text("This branch has no upstream. Set a tracking branch in Git to compare updates.")
          .foregroundStyle(Palette.detail)
      }
      ActionRow {
        if repo.behind > 0 && repo.ahead == 0 && repo.hasCommit {
          Button("Pull updates…") { confirmPull = true }.buttonStyle(
            HarnexitButtonStyle(primary: true)
          ).disabled(model.fetching)
        }
        Button(model.fetching ? "Checking…" : "Check for updates") { model.fetchTeam() }.disabled(
          model.fetching
        )
        .help("Checks the remote without changing your working files.")
      }
    }.flowPanel()
  }
  func changes(_ repo: TeamRepo.Status) -> some View {
    let files = repo.files.filter { $0.state.shareable || $0.state == .conflicted }
    let conflicts = files.contains { $0.state == .conflicted }
    return VStack(alignment: .leading, spacing: 12) {
      Label("Your changes", systemImage: "arrow.up.circle").scaledFont(.headline)
      if files.isEmpty {
        Text("No local changes to agent files.").foregroundStyle(Palette.detail)
      } else {
        Text("\(plural(files.count,"changed file"))").scaledFont(.body)
        ForEach(files.prefix(3)) { file in fileLink(file.path, file.state.title, incoming: false) }
        if files.count > 3 { Text("See all changes in the file list.").scaledFont(.callout) }
        if conflicts {
          warning("Resolve conflicts in your Git app before sharing.")
        } else if repo.hasCommit && repo.remote != nil {
          Text("Choose which files to commit and push to a new branch for team review.").scaledFont(
            .callout
          ).foregroundStyle(Palette.detail)
          Button("Review and share…") { model.sharingWithTeam = true }.buttonStyle(
            HarnexitButtonStyle(primary: repo.behind == 0)
          ).disabled(model.fetching)
        }
      }
    }.flowPanel()
  }
  func fileLink(_ path: String, _ state: String, incoming: Bool) -> some View {
    Button {
      search = ""
      selection = (incoming ? "in:" : "file:") + path
    } label: {
      HStack {
        Text(path).font(display.pathFont).lineLimit(1).truncationMode(.middle)
        Spacer()
        Text(state).scaledFont(.caption)
        Image(systemName: "chevron.right").scaledFont(.caption)
      }.padding(10).background(Palette.surface, in: RoundedRectangle(cornerRadius: 8)).contentShape(
        Rectangle())
    }.buttonStyle(.plain).help(path)
  }
  @ViewBuilder func section(_ title: String, _ files: [TeamRepo.File]) -> some View {
    if !files.isEmpty {
      Section {
        ForEach(files) { file in
          row(
            file.path, file.labels, state: file.state.title, icon: file.state.icon,
            id: "file:" + file.path
          )
          .id("file:" + file.path)
        }
      } header: {
        header(title + " · \(files.count)")
      }
    }
  }

  func header(_ title: String) -> some View {
    Text(title).scaledFont(.subheadline, weight: .semibold).foregroundStyle(Palette.detail)
      .lineLimit(3).fixedSize(horizontal: false, vertical: true).help(title)
  }

  func row(_ path: String, _ labels: [String], state: String, icon: String, id: String)
    -> some View
  {
    WorkspaceChoice(selected: selection == id, icon: icon, action: { selection = id }) {
      VStack(alignment: .leading, spacing: 3) {
        Text((path as NSString).lastPathComponent).scaledFont(.headline).lineLimit(2).fixedSize(
          horizontal: false, vertical: true
        )
        .truncationMode(.middle)
        let parent = (path as NSString).deletingLastPathComponent
        if !parent.isEmpty {
          Text(parent).font(display.pathFont).lineLimit(1).truncationMode(.middle)
        }
        Text(state + " · " + labels.joined(separator: ", ")).scaledFont(.caption).foregroundStyle(
          selection == id ? Palette.ink : Palette.detail
        ).lineLimit(2).fixedSize(horizontal: false, vertical: true)
      }
    }.help(path)
  }
}

/// One file of Harnexit Git Sync: what it is, its change, and editing it.
struct RepoDetail: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  let path: String
  let labels: [String]
  let incoming: Bool
  let explanation: String
  var state: TeamRepo.State?
  @ViewState var text: String?
  @ViewState var problem: String?

  var body: some View {
    let url = model.home?.appendingPathComponent(path)
    let exists = url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Text((path as NSString).lastPathComponent).scaledFont(.title2, weight: .bold)
        Text(path).font(display.pathFont).foregroundStyle(Palette.detail)
        VStack(alignment: .leading, spacing: 10) {
          Label(labels.joined(separator: ", "), systemImage: "doc.text").scaledFont(.headline)
          let readers =
            TeamRepo.readers(path)
            + model.installations.filter { row in
              row.roots.contains { path.hasPrefix($0.rawValue + "/skills/") }
            }.map { $0.harness.rawValue }
          if !readers.isEmpty {
            Text("Used by " + Set(readers).sorted().joined(separator: ", ")).foregroundStyle(
              Palette.detail)
          }

          Text(explanation).scaledFont(.callout)
          ActionRow {
            if !incoming, exists, ContextShare.editable(path) {
              Button {
                model.editFile(path)
              } label: {
                Text("Edit").scaledFont(.body)
              }.buttonStyle(HarnexitButtonStyle(primary: true))
                .help("Edit here. Harnexit checks the format before saving.")
            }
            if exists, let url {
              Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
          }
        }.flowPanel()
        Text(heading).scaledFont(.headline)
        if let problem {
          Label(problem, systemImage: "exclamationmark.triangle").scaledFont(.callout)
            .foregroundStyle(Palette.detail)
        } else if let text {
          if text.hasPrefix("diff --git") {
            ChangeComparison(patch: text)
            DisclosureGroup("Git details") { DiffText(text: text) }
          } else {
            if state == .new || state == .added {
              Text("This file has never been committed. There is no previous version to compare.")
            }
            Text(text.isEmpty ? "Empty" : text).codePreview()
          }
        } else {
          ProgressView().controlSize(.small)
        }
      }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }
    .textSelection(.enabled)
    .task(id: path + "\(incoming)\(model.contextVersion)\(model.repo?.behind ?? 0)") {
      await load()
    }
  }

  var heading: String {
    if incoming { return "The team's change" }
    switch state {
    case .changed, .deleted, .conflicted: return "Your change since the last commit"
    case .new, .added: return "New file"
    default: return "File"
    }
  }

  func load() async {
    text = nil
    problem = nil
    guard let home = model.home else { return }
    let path = path
    let incoming = incoming
    let result = await Task.detached {
      Result { try TeamRepo.diff(home, path: path, incoming: incoming) }
    }.value
    guard !Task.isCancelled else { return }
    switch result {
    case .success(let value): text = value
    case .failure(let error): problem = error.localizedDescription
    }
  }
}

struct ChangeComparison: View {
  let patch: String
  var body: some View {
    let lines = patch.split(separator: "\n", omittingEmptySubsequences: false)
    let changes = lines.drop(while: { !$0.hasPrefix("@@") }).prefix(5000)
    if changes.isEmpty {
      Text("File contents or permissions changed. Open Git details for the file metadata.")
    } else {
      ForEach([true, false], id: \.self) { before in
        Text(before ? "Before" : "After").scaledFont(.headline)
        Text(excerpt(changes, before: before)).codePreview()
      }
      if lines.count > 5000 { Text("Showing the first 5,000 lines of changes.") }
    }
  }
  func excerpt(_ lines: ArraySlice<Substring>, before: Bool) -> AttributedString {
    var output = AttributedString()
    for line in lines {
      if line.hasPrefix("@@") {
        if !output.characters.isEmpty { output += AttributedString("…\n") }
        continue
      }
      guard let prefix = line.first, prefix == " " || prefix == (before ? "-" : "+") else {
        continue
      }
      var fragment = AttributedString(String(line.dropFirst()) + "\n")
      if prefix != " " {
        fragment[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] =
          before ? Palette.destructive : Palette.added
      }
      output += fragment
    }
    return output.characters.isEmpty ? AttributedString("Empty") : output
  }
}

/// A unified diff with added and removed lines in colour, or plain text.
struct DiffText: View {
  let text: String
  var body: some View {
    Text(text.hasPrefix("diff --git") ? colored : AttributedString(text)).codePreview()
  }
  var colored: AttributedString {
    var result = AttributedString()
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    for line in lines.prefix(5000) {
      var part = AttributedString(line + "\n")
      if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("diff ")
        || line.hasPrefix("index ")
      {
        part[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Palette.detail
      } else if line.hasPrefix("+") {
        part[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Palette.added
      } else if line.hasPrefix("-") {
        part[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Palette.destructive
      } else if line.hasPrefix("@@") {
        part[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Palette.accent
      }
      result += part
    }
    if lines.count > 5000 { result += AttributedString("… \(lines.count - 5000) more lines") }
    return result
  }
}

/// Share with team: choose files, read the warnings, name the branch.
struct RepoShareSheet: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  let repo: TeamRepo.Status
  @ViewState var chosen: Set<String>
  @ViewState var summary = "Update agent context"
  @ViewState var branch = TeamRepo.suggestedBranch()
  @ViewState var warnings: [String] = []

  init(repo: TeamRepo.Status) {
    self.repo = repo
    _chosen = ViewState(initialValue: Set(repo.shareable.map(\.path)))
  }

  var body: some View {
    let host =
      repo.remote.flatMap { TeamRepo.pullRequestURL(remote: $0, branch: branch) } != nil
    VStack(alignment: .leading, spacing: 12) {
      Text("Share with team").scaledFont(.title, weight: .bold)
      if !repo.pushDestinations.isEmpty {
        Text("Push to " + repo.pushDestinations.joined(separator: ", ")).scaledFont(.headline)
      }
      Text(
        "Git hooks are disabled. Use your Git client if this repository relies on hooks or Git LFS uploads."
      ).scaledFont(.callout).foregroundStyle(Palette.warningInk)
      Text(
        "Harnexit commits only the files you choose, on a new branch, and pushes it with your own Git sign-in. "
          + (host
            ? "Then it opens the page to create the pull request."
            : "Then open a pull request for the branch on your Git host.")
          + " Other changes in the repository stay as they are."
      ).scaledFont(.callout).foregroundStyle(Palette.detail)
      ScrollView {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(repo.shareable) { file in
            Toggle(isOn: binding(file.path)) {
              VStack(alignment: .leading, spacing: 1) {
                Text(file.path).font(display.pathFont)
                Text(file.state.title + " · " + file.labels.joined(separator: ", "))
                  .scaledFont(.caption).foregroundStyle(Palette.detail)
              }
            }.toggleStyle(.checkbox).groupedRow()
          }
          ForEach(warnings, id: \.self) { note in
            Label(note, systemImage: "exclamationmark.triangle").scaledFont(.callout)
              .foregroundStyle(Palette.warningInk).padding(10)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(Palette.warning, in: RoundedRectangle(cornerRadius: 8))
          }
        }
      }
      Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
        GridRow {
          Text("Message").scaledFont(.body).gridColumnAlignment(.trailing)
          TextField("Message", text: $summary).labelsHidden().workspaceField()
        }
        GridRow {
          Text("Branch").scaledFont(.body)
          TextField("Branch", text: $branch).labelsHidden().font(display.pathFont)
            .workspaceField()
        }
      }
      HStack {
        Spacer()
        Button("Cancel") { model.sharingWithTeam = false }.keyboardShortcut(.cancelAction)
        Button {
          model.shareWithTeam(chosen.sorted(), message: summary, branch: branch)
        } label: {
          Text("Share \(plural(chosen.count, "file"))").scaledFont(.body)
        }.buttonStyle(HarnexitButtonStyle(primary: true))
          .disabled(
            chosen.isEmpty || summary.trimmingCharacters(in: .whitespaces).isEmpty
              || branch.trimmingCharacters(in: .whitespaces).isEmpty)
      }
    }
    .padding(24).workspaceSheet()
    .task(id: chosen) {
      let root = repo.root
      let paths = chosen.sorted()
      warnings = await Task.detached { TeamRepo.warnings(root, paths: paths) }.value
    }
  }

  func binding(_ path: String) -> Binding<Bool> {
    Binding {
      chosen.contains(path)
    } set: { on in
      if on { chosen.insert(path) } else { chosen.remove(path) }
    }
  }
}

/// Clone from URL: the address, the parent folder, and where it lands.
struct CloneSheet: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  @ViewState var address = ""
  @ViewState var parent = TeamRepo.suggestedParent(
    home: FileManager.default.homeDirectoryForCurrentUser)

  var body: some View {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let destination = Result {
      try TeamRepo.cloneDestination(url: address, parent: parent, home: home)
    }
    VStack(alignment: .leading, spacing: 14) {
      Text("Clone a team repository").scaledFont(.title, weight: .bold)
      Text(
        "Paste the address from your Git host's Clone button. Harnexit runs git clone with your own Git sign-in, then opens the clone."
      ).scaledFont(.callout).foregroundStyle(Palette.detail)
      TextField("https://github.com/team/service.git", text: $address)
        .font(display.pathFont).workspaceField()
      HStack(spacing: 10) {
        Text("Into").scaledFont(.body)
        Text((parent.path as NSString).abbreviatingWithTildeInPath).font(display.pathFont)
          .lineLimit(1).truncationMode(.middle)
          .padding(.horizontal, 8).padding(.vertical, 3)
          .background(Palette.control, in: RoundedRectangle(cornerRadius: 6))
        Spacer()
        Button("Choose…") {
          if let url = folder(title: "Clone into this folder") { parent = url }
        }
      }
      if !address.isEmpty {
        switch destination {
        case .success(let url):
          Label(
            "Creates " + (url.path as NSString).abbreviatingWithTildeInPath,
            systemImage: "folder.badge.plus"
          ).scaledFont(.callout)
        case .failure(let error):
          Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
            .scaledFont(.callout).foregroundStyle(Palette.warningInk)
        }
      }
      if parent.standardizedFileURL.path == home.standardizedFileURL.path {
        Text("Clones don't go straight into your home folder, so Harnexit uses ~/Developer.")
          .scaledFont(.caption).foregroundStyle(Palette.detail)
      }
      Spacer(minLength: 0)
      HStack {
        Spacer()
        Button("Cancel") { model.cloning = false }.keyboardShortcut(.cancelAction)
        Button {
          if case .success(let url) = destination { model.cloneRepo(address, to: url) }
        } label: {
          Text("Clone").scaledFont(.body)
        }.buttonStyle(HarnexitButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
          .disabled((try? destination.get()) == nil)
      }
    }
    .padding(24).workspaceSheet()
  }
}

/// Edits one context file. The save checks its format first and refuses if
/// the file changed since it was opened.
struct FileEditorView: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  let item: FileEditor
  var body: some View {
    DocumentEditor(
      title: (item.path as NSString).lastPathComponent,
      subtitle: item.path + " · " + (item.promptOnly ? "Instructions" : format),
      note: item.promptOnly
        ? "Only the instructions change. All configuration fields stay intact." : note,
      action: item.before == nil ? "Create file" : "Save", original: item.text,
      cancel: { model.fileEditor = nil }, save: { model.saveFile(item, text: $0) })
  }

  var format: String {
    let name = item.path.lowercased()
    if name.hasSuffix(".json") || name.hasSuffix(".jsonc") { return "JSON, checked before saving" }
    if name.hasSuffix(".toml") { return "TOML, checked before saving" }
    if name.hasSuffix(".md") || name.hasSuffix(".mdc") {
      return "Markdown, its header checked before saving"
    }
    return "Text"
  }

  var note: String {
    if TeamRepo.isPersonal(item.path) { return "A personal file. It stays on this Mac." }
    if model.repo != nil { return "Saved here only. Share it from Harnexit Git Sync." }
    return "Harnexit keeps the previous version in its vault."
  }
}
