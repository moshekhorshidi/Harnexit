import AppKit
import HarnexitKit
import SwiftUI

/// One file of Harnexit Git Sync: what it is, its change, and editing it.
struct RepoDetail: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  let path: String
  let labels: [String]
  let incoming: Bool
  let explanation: String
  var state: TeamRepo.State?
  @ViewState var change: TeamRepo.FileChange?
  @ViewState var problem: String?

  var body: some View {
    let url = model.home?.appendingPathComponent(path)
    let exists = model.home.map { TeamRepo.isRegularFile($0, path: path) } ?? false
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Text(verbatim: revealingHidden((path as NSString).lastPathComponent)).scaledFont(
          .title2, weight: .bold)
        Text(verbatim: revealingHidden(path)).font(display.pathFont).foregroundStyle(Palette.detail)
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
        } else if let change {
          if let notice = change.notice {
            Label(notice.rawValue, systemImage: "exclamationmark.triangle")
              .scaledFont(.headline).foregroundStyle(Palette.warningInk)
          }
          if change.isPatch {
            ChangeComparison(patch: change.text, hasModeNotice: change.notice != nil)
            DisclosureGroup("Git details") { DiffText(text: change.text) }
          } else {
            if state == .new || state == .added {
              Text("This file has never been committed. There is no previous version to compare.")
            }
            Text(verbatim: change.text.isEmpty ? "Empty" : revealingHidden(change.text))
              .codePreview()
            if change.truncated {
              Label("Only the first 256 KB are shown.", systemImage: "exclamationmark.triangle")
                .scaledFont(.callout)
            }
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
    change = nil
    problem = nil
    guard let home = model.home else { return }
    let path = path
    let incoming = incoming
    let result = await Task.detached {
      Result { try TeamRepo.diff(home, path: path, incoming: incoming) }
    }.value
    guard !Task.isCancelled else { return }
    switch result {
    case .success(let value): change = value
    case .failure(let error): problem = revealingHidden(error.localizedDescription)
    }
  }
}

struct ChangeComparison: View {
  let patch: String
  var hasModeNotice = false
  var changes: ArraySlice<DiffLine> { DiffLine.changes(in: patch, limit: 5001) }
  var body: some View {
    let allChanges = changes
    let changes = allChanges.prefix(5000)
    if changes.isEmpty {
      Text("File contents or permissions changed. Open Git details for the file metadata.")
    } else {
      if !hasModeNotice && allChanges.count <= 5000 && Self.sameText(allChanges) {
        Text("The text is the same. Only line endings change.")
      }
      ForEach([true, false], id: \.self) { before in
        Text(before ? "Before" : "After").scaledFont(.headline)
        Text(excerpt(changes, before: before)).codePreview()
      }
      if allChanges.count > 5000 { Text("Showing the first 5,000 lines of changes.") }
    }
  }
  static func sameText(_ lines: ArraySlice<DiffLine>) -> Bool {
    func side(_ kind: DiffLine.Kind) -> [Data] {
      lines.filter { $0.kind == kind || $0.kind == .context || $0.kind == .hunk }
        .map { Data($0.original.utf8) }
    }
    return lines.contains { $0.kind == .added } && side(.removed) == side(.added)
  }
  func excerpt(_ lines: ArraySlice<DiffLine>, before: Bool) -> AttributedString {
    var output = AttributedString()
    for line in lines {
      if line.kind == .hunk {
        if !output.characters.isEmpty { output += AttributedString("…\n") }
        continue
      }
      // Git adds only the "No newline at end of file" note. Anything else is shown.
      if line.kind == .note && (line.text.isEmpty || line.text.hasPrefix("\\")) { continue }
      guard line.kind != (before ? .added : .removed) else { continue }
      var fragment = AttributedString(line.text + "\n")
      if line.kind == .added || line.kind == .removed {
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
    Text(text.hasPrefix("diff --git") ? colored : AttributedString(revealingHidden(text)))
      .codePreview()
  }
  var colored: AttributedString {
    var result = AttributedString()
    let lines = reviewLines(text)
    for line in lines.prefix(5000) {
      var part = AttributedString(revealingHidden(line) + "\n")
      let marker = line.utf8.first
      if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("diff ")
        || line.hasPrefix("index ")
      {
        part[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Palette.detail
      } else if marker == UInt8(ascii: "+") {
        part[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Palette.added
      } else if marker == UInt8(ascii: "-") {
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
