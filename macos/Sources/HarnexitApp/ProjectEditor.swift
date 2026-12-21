import HarnexitKit
import SwiftUI

struct ProjectDraft: Identifiable {
  let id = UUID()
  var name = ""
  var expected: [UUID]?
}

struct ProjectEditor: View {
  @EnvironmentObject private var model: Model
  let project: ProjectDraft
  let assets: [Asset]
  let names: Set<String>
  let onSaved: (String) -> Void
  let close: () -> Void
  @ViewState private var name: String
  @ViewState private var selected: Set<UUID>
  @ViewState private var search = ""

  init(
    project: ProjectDraft, assets: [Asset], names: Set<String>,
    onSaved: @escaping (String) -> Void = { _ in }, close: @escaping () -> Void
  ) {
    self.project = project
    self.assets = assets
    self.names = names
    self.onSaved = onSaved
    self.close = close
    _name = ViewState(initialValue: project.name)
    _selected = ViewState(initialValue: Set(project.expected ?? []))
  }

  var body: some View {
    let creating = project.expected == nil
    let key = creating ? name.trimmingCharacters(in: .whitespacesAndNewlines) : project.name
    let duplicate = creating && names.contains(key)
    let visible = assets.filter {
      search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
        || $0.summary?.localizedCaseInsensitiveContains(search) == true
    }
    .sorted { $0.name < $1.name }
    let save = {
      model.saveProject(
        key, selected, expected: project.expected,
        saved: {
          onSaved(key)
          close()
        })
    }
    EditorPanel(
      title: creating ? "New project" : project.name,
      subtitle: "Choose library skills to sync together",
      note: duplicate ? "That project name is taken." : "Selected skills: \(selected.count)",
      action: creating ? "Create project" : "Save changes",
      dirty: name != project.name || selected != Set(project.expected ?? []),
      valid: !key.isEmpty && !duplicate && !selected.isEmpty, cancel: close,
      save: save
    ) {
      VStack(alignment: .leading, spacing: 10) {
        if creating {
          Text("Project name").scaledFont(.headline)
          TextField("For example, Release QA", text: $name).workspaceField()
        }
        Text("Choose at least one skill").scaledFont(.headline)
        TextField("Find a skill", text: $search).workspaceField()
        List(visible) { asset in
          Toggle(
            isOn: Binding(
              get: { selected.contains(asset.id) },
              set: { on in
                if on { selected.insert(asset.id) } else { selected.remove(asset.id) }
              })
          ) {
            VStack(alignment: .leading, spacing: 3) {
              Text(asset.name + (asset.archived == true ? " (archived)" : "")).scaledFont(.headline)
              if let summary = asset.summary {
                Text(summary).scaledFont(.callout).foregroundStyle(Palette.detail).lineLimit(2)
              }
            }.padding(.vertical, 5)
          }
        }.overlay {
          if visible.isEmpty { ContentUnavailableView.search(text: search) }
        }
      }
    }
  }
}
