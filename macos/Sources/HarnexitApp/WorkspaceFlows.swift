import AppKit
import HarnexitKit
import SwiftUI

extension View {
  func flowPanel() -> some View {
    padding(18).frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.panel, in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.border))
  }
}

struct FirstSteps<Actions: View>: View {
  let icon: String
  let title: String
  let detail: String
  let steps: [(String, String, String)]
  @ViewBuilder var actions: Actions
  var body: some View {
    WelcomeLayout(icon: icon, title: title, detail: detail) {
      VStack(alignment: .leading, spacing: 14) {
        ForEach(steps.indices, id: \.self) { i in
          let step = steps[i]
          if i > 0 { Divider() }
          HStack(spacing: 14) {
            Image(systemName: step.0).scaledFont(.title2).frame(width: 38, height: 38)
              .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
              Text(step.1).scaledFont(.headline)
              Text(step.2).scaledFont(.callout).foregroundStyle(Palette.detail).fixedSize(
                horizontal: false, vertical: true)
            }
          }
        }
      }.flowPanel()
      ActionRow { actions }
    }
  }
}

struct WelcomeLayout<Content: View>: View {
  let icon: String
  let title: String
  let detail: String
  @ViewBuilder var content: Content

  var body: some View {
    GeometryReader { geometry in
      ScrollView {
        VStack(spacing: 20) {
          Image(systemName: icon).font(.system(size: 34, weight: .medium)).foregroundStyle(
            Palette.accent
          )
          .frame(width: 76, height: 76).background(
            Palette.change, in: RoundedRectangle(cornerRadius: 21))
          VStack(spacing: 8) {
            Text(title).scaledFont(.largeTitle, weight: .bold)
            Text(detail).scaledFont(.body).foregroundStyle(Palette.detail).frame(maxWidth: 465)
          }.multilineTextAlignment(.center)
          content
        }.frame(maxWidth: 540).padding(28).frame(
          maxWidth: .infinity, minHeight: geometry.size.height)
      }
    }
  }
}

struct ProjectsView: View {
  @EnvironmentObject var model: Model
  var importSkill: () -> Void
  @ViewState var draft: ProjectDraft?
  @ViewState var selection: String?
  @ViewState var deleting: String?
  @ViewState var search = ""
  var assets: [Asset] { model.library?.assets ?? [] }
  var profiles: [String: [UUID]] { model.library?.profiles ?? [:] }
  var keys: [String] {
    profiles.keys.filter { search.isEmpty || $0.matchesSearch(search) }.sorted()
  }
  func create() {
    model.fileProblem = nil
    draft = ProjectDraft()
  }
  var body: some View {
    Group {
      if profiles.isEmpty {
        FirstSteps(
          icon: "folder.badge.plus", title: "Create your first project",
          detail:
            "A project is a group of skills you can install together. For example, a release project could include code review and testing.",
          steps: [
            (
              "books.vertical", "Choose skills",
              assets.isEmpty
                ? "Import your first skill from Harnesses to get started."
                : "Select the skills you want from your library."
            ),
            ("folder", "Save the group", "Give it a name you’ll recognize, like Release QA."),
            (
              "arrow.triangle.2.circlepath", "Sync when you’re ready",
              "Choose a harness and review each change before installing."
            ),
          ]
        ) {
          if assets.isEmpty {
            Button("Import a skill…", action: importSkill).buttonStyle(
              HarnexitButtonStyle(primary: true))
          } else {
            Button(action: create) { Label("New project…", systemImage: "plus") }.buttonStyle(
              HarnexitButtonStyle(primary: true))
          }
        }
      } else {
        HStack(spacing: 0) {
          VStack(alignment: .leading, spacing: 14) {
            Button(action: create) {
              Label("New project…", systemImage: "plus").frame(maxWidth: .infinity)
            }.buttonStyle(HarnexitButtonStyle(primary: true))
            TextField("Find a project", text: $search).workspaceField()
            WorkspaceChoices(
              ids: keys, selection: Binding(get: { current }, set: { selection = $0 })
            ) {
              ForEach(keys, id: \.self) { key in
                WorkspaceChoice(
                  selected: current == key, icon: "folder", action: { selection = key }
                ) {
                  VStack(alignment: .leading, spacing: 4) {
                    Text(key).scaledFont(.headline)
                    Text(plural(profiles[key]?.count ?? 0, "skill")).scaledFont(.caption)
                  }
                }.id(key)
              }
            }
          }.padding(16).frame(
            minWidth: 185, idealWidth: 230, maxWidth: 265, maxHeight: .infinity, alignment: .top
          ).background(Palette.surface)
          Divider()
          if let key = current { project(key) } else { ContentUnavailableView.search(text: search) }
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .sheet(item: $draft) { item in
        ProjectEditor(
          project: item, assets: assets, names: Set(profiles.keys),
          onSaved: { key in
            search = ""
            selection = key
          }
        ) { draft = nil }
      }
      .confirmationDialog(
        "Delete this project?",
        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
        presenting: deleting
      ) { key in
        Button("Delete " + key, role: .destructive) {
          let expected = profiles[key] ?? []
          model.changeLibrary(done: "Project deleted.") {
            try $0.deleteProfile(key, expected: expected)
          }
        }
      } message: { _ in
        Text("Library skills and installed copies will stay where they are.")
      }
  }
  var current: String? { keys.first { $0 == selection } ?? keys.first }
  func project(_ key: String) -> some View {
    let members = assets.filter { profiles[key]?.contains($0.id) == true }.sorted {
      $0.name < $1.name
    }
    return ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        Text(key).scaledFont(.largeTitle, weight: .bold)
        ActionRow {
          Menu {
            Section("Choose a destination") {
              ForEach(Harness.allCases) { target in
                Button(target.rawValue) { model.plan(members.map(\.name), target, true) }
              }
            }
          } label: {
            Label("Sync skills…", systemImage: "arrow.triangle.2.circlepath").dropdownLabel()
          }.fixedSize().disabled(members.isEmpty)
          Button("Edit skills…") {
            model.fileProblem = nil
            draft = ProjectDraft(name: key, expected: profiles[key])
          }
          Button(role: .destructive) {
            deleting = key
          } label: {
            Label("Delete project…", systemImage: "trash")
          }
        }
        Text("Choose Sync skills to select a harness and review the changes before installing.")
          .scaledFont(.callout).foregroundStyle(Palette.detail)
        Divider()
        Text("Skills in this project (\(members.count))").scaledFont(.headline)
        LazyVStack(spacing: 10) {
          ForEach(members) { asset in
            HStack(alignment: .top, spacing: 12) {
              Image(systemName: "doc.text").scaledFont(.title2).foregroundStyle(Palette.accent)
              VStack(alignment: .leading, spacing: 5) {
                Text(asset.name + (asset.archived == true ? " (archived)" : "")).scaledFont(
                  .headline)
                if let description = asset.summary {
                  Text(description).scaledFont(.callout).foregroundStyle(Palette.detail)
                }
              }
            }.flowPanel()
          }
        }
      }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
