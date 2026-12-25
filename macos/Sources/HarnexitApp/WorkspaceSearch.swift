import HarnexitKit
import OSLog
import SwiftUI

private struct SearchRequest: Equatable {
  let version: Int
  let term: String
}

struct WorkspaceSearch: View {
  @EnvironmentObject var model: Model
  @Binding var query: String
  var focusRequest = 0
  let open: (ProjectFile.Target) -> Void
  @ViewState private var results: [ProjectFile.Match]?
  @ViewState private var displayedTerm = ""
  @ViewState private var choiceLimits: [String: Int] = [:]
  @ViewState private var limit = 50
  @FocusState private var focused: Bool
  var body: some View {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    VStack(alignment: .leading, spacing: 12) {
      TextField("Search workspace files by name or path", text: $query).workspaceField().focused(
        $focused)
      if let matches = results {
        Text(plural(matches.count, "result") + " in this workspace").scaledFont(.callout)
          .foregroundStyle(Palette.detail)
        if matches.isEmpty {
          ContentUnavailableView(
            "No matching files", systemImage: "doc.text.magnifyingglass",
            description: Text(
              "Search the agent files, skills and configurations recognized by Harnexit."))
        } else {
          ScrollView {
            LazyVStack(spacing: 8) {
              ForEach(matches.prefix(limit)) { match in
                VStack(alignment: .leading, spacing: 0) {
                  if match.choices.count > 1 {
                    HStack {
                      Text(match.title).scaledFont(.headline)
                      Spacer()
                      Text("Open in…").scaledFont(.callout).foregroundStyle(Palette.detail)
                    }.padding(12)
                  }
                  let count = choiceLimits[match.id] ?? 8
                  ForEach(match.choices.prefix(count)) { file in
                    if match.choices.count > 1 { Divider() }
                    result(file)
                  }
                  if match.choices.count > count {
                    Button("Show more destinations (\(match.choices.count - count) remaining)") {
                      choiceLimits[match.id] = count + 25
                    }.padding(12)
                  }
                }.background(Palette.surface, in: RoundedRectangle(cornerRadius: 10))
              }
              if matches.count > limit {
                Button("Show more results") { limit += 100 }
              }
            }
          }.id(displayedTerm).disabled(term != displayedTerm)
        }
      } else {
        ProgressView("Finding files…")
      }
    }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .onAppear { focused = true }
      .onChange(of: focusRequest) { _, _ in focused = true }
      .task(id: SearchRequest(version: model.contextVersion, term: term)) {
        await update(term)
      }
  }

  private func update(_ term: String) async {
    guard let home = model.home else {
      results = []
      return
    }
    let version = model.contextVersion
    if model.searchIndex == nil {
      results = nil
      let build = ProjectFile.builder(model)
      let previous = model.previousIndex
      model.searchIndex = Task.detached(priority: .userInitiated) {
        SearchIndex(build(ServerFile.discover(home)), previous: previous)
      }
    }
    do {
      if !term.isEmpty { try await Task.sleep(for: .milliseconds(150)) }
      guard let index = await model.searchIndex?.value else { return }
      try Task.checkCancellation()
      guard version == model.contextVersion else { return }
      model.previousIndex = index
      let worker = Task.detached(priority: .userInitiated) { try index.results(term) }
      let found = try await withTaskCancellationHandler {
        try await worker.value
      } onCancel: {
        worker.cancel()
      }
      try Task.checkCancellation()
      guard version == model.contextVersion else { return }
      limit = 50
      choiceLimits = [:]
      displayedTerm = term
      results = found
    } catch { return }
  }
  func result(_ file: ProjectFile) -> some View {
    Button {
      open(file.target)
    } label: {
      HStack(spacing: 12) {
        Image(systemName: file.target.tab.icon).frame(width: 24).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          Text(file.name).scaledFont(.headline).lineLimit(2)
          Text(file.path).scaledFont(.caption, design: .monospaced).foregroundStyle(Palette.detail)
            .lineLimit(2).truncationMode(.middle)
        }
        Spacer()
        Text(file.destination).scaledFont(.callout, weight: .semibold).multilineTextAlignment(
          .trailing)
        Image(systemName: "chevron.right").accessibilityHidden(true)
      }.padding(12).contentShape(Rectangle())
    }.buttonStyle(.plain).textSelection(.disabled).help(
      "Open " + file.path + " in " + file.destination)
  }

}
