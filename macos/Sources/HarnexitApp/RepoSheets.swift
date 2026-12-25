import AppKit
import HarnexitKit
import SwiftUI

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
        repo.unsupportedNotice
          ?? "Git hooks are disabled. Use your Git client if this repository relies on hooks or Git LFS uploads."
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
