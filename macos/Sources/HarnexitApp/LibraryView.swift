import HarnexitKit
import SwiftUI

struct LibraryView: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  @ViewState var search = ""
  @ViewState var choice: UUID?
  @ViewState var archived = false
  @ViewState var recent = false
  @ViewState var selected: Asset?
  @ViewState var revision = ""
  @ViewState var renaming: Asset?
  @ViewState var newName = ""
  @ViewState var operation: LibraryOperation?
  var importSkill: () -> Void
  var projects: () -> Void
  var visible: [Asset] {
    (model.library?.assets ?? []).filter {
      ($0.archived == true) == archived
        && (search.isEmpty || $0.name.matchesSearch(search)
          || $0.summary?.matchesSearch(search) == true)
    }.sorted {
      let a = $0.modifiedAt ?? $0.savedAt?[$0.current] ?? .distantPast
      let b = $1.modifiedAt ?? $1.savedAt?[$1.current] ?? .distantPast
      return recent && a != b
        ? a > b : $0.name.localizedStandardCompare($1.name) == .orderedAscending
    }
  }
  var body: some View {
    let items = visible
    let current = items.first { $0.id == choice } ?? items.first
    libraryContent(items, current: current).frame(maxWidth: .infinity, maxHeight: .infinity)
      .confirmationDialog(
        operation?.title ?? "",
        isPresented: Binding(get: { operation != nil }, set: { if !$0 { operation = nil } }),
        presenting: operation
      ) { op in
        Button(op.confirm, role: op.undoable ? nil : .destructive, action: op.action)
        if op.offerBackup {
          Button("Export a backup first…") { exportBackup() }
        }
        Button("Cancel", role: .cancel) {}
      } message: { op in
        Text(op.detail)
      }
      .alert(
        "Rename skill",
        isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
        presenting: renaming
      ) { asset in
        TextField("Skill name", text: $newName)
        Button("Cancel", role: .cancel) {}
        Button("Rename") {
          let target = newName
          model.changeLibrary(done: "Renamed to " + target + ".") {
            try $0.renameSkill(asset, to: target)
          }
        }.disabled(newName.isEmpty || newName == asset.name)
      } message: { asset in
        Text(
          "Rename " + asset.name
            + " and its tracked folders in this workspace, including imported originals. Use lowercase letters, digits and single hyphens, up to 64 characters."
        )
      }
      .sheet(item: $selected) { asset in
        history(asset)
      }
  }

  private func libraryContent(_ items: [Asset], current: Asset?) -> some View {
    Group {
      if model.library?.assets.isEmpty != false {
        FirstSteps(
          icon: "books.vertical", title: "Build your skill library",
          detail: "Keep a version history of your skills and reuse them across harnesses.",
          steps: [
            (
              "square.and.arrow.down", "Choose a skill",
              "Import an existing skill from a harness or install a new one from a folder or GitHub."
            ),
            (
              "doc.text.magnifyingglass", "Review the files",
              "Check the instructions and supporting files before saving a copy."
            ),
            (
              "arrow.triangle.2.circlepath", "Reuse your skills",
              "Sync one skill to a harness or group several in a project."
            ),
          ]
        ) {
          skillActions.frame(maxWidth: 300)
        }
      } else {
        GeometryReader { bounds in
          HStack(spacing: 0) {
            skillList(items, current: current).padding(16).frame(
              maxWidth: min(275, max(195, bounds.size.width * 0.34)), maxHeight: .infinity,
              alignment: .top
            ).background(Palette.surface)
            Divider()
            if let current {
              details(current).id(current.id)
            } else {
              VStack(spacing: 12) {
                Image(systemName: search.isEmpty ? "archivebox" : "magnifyingglass").scaledFont(
                  .largeTitle)
                Text(
                  search.isEmpty
                    ? (archived ? "No archived skills" : "All skills are archived")
                    : "No matching skills"
                ).scaledFont(.title2, weight: .bold)
                if !search.isEmpty {
                  Button("Clear search") { search = "" }
                } else {
                  Button(archived ? "Show active skills" : "Show archived skills") {
                    archived.toggle()
                  }
                }
              }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
          }
        }
      }
    }
  }

  private var skillActions: some View {
    VStack(spacing: 7) {
      Button(action: importSkill) {
        Label("Import skill…", systemImage: "square.stack")
          .frame(maxWidth: .infinity).contentShape(Rectangle())
      }.buttonStyle(HarnexitButtonStyle(primary: true))
        .help("Copy an existing skill from a harness into your library.")
      Button {
        model.adding = .sources(nil)
      } label: {
        Label("Install skill…", systemImage: "square.and.arrow.down")
          .frame(maxWidth: .infinity).contentShape(Rectangle())
      }.buttonStyle(HarnexitButtonStyle())
        .help("Review a new skill from a folder or GitHub before installing it.")
    }.disabled(model.busy)
  }

  private func skillList(_ items: [Asset], current: Asset?) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      skillActions
      Picker("Skills", selection: $archived) {
        Text("Active").tag(false)
        Text("Archived").tag(true)
      }.pickerStyle(.segmented).labelsHidden()
      TextField("Find a skill", text: $search).workspaceField()
      Picker("Sort by", selection: $recent) {
        Text("Name").tag(false)
        Text("Last modified").tag(true)
      }.workspacePicker().labelsHidden()
      WorkspaceChoices(
        ids: items.map(\.id), selection: Binding<UUID?>(get: { current?.id }, set: { choice = $0 })
      ) {
        ForEach(items) { asset in
          WorkspaceChoice(
            selected: current?.id == asset.id, icon: archived ? "archivebox" : "doc.text",
            action: { choice = asset.id }
          ) {
            VStack(alignment: .leading, spacing: 4) {
              Text(asset.name).scaledFont(.headline).lineLimit(2)
              if let date = asset.modifiedAt ?? asset.savedAt?[asset.current] {
                Text(display.dateStyle.format(date)).scaledFont(.caption)
              }
            }
          }.id(asset.id)
        }
      }
    }
  }

  private func history(_ asset: Asset) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(asset.name + " history").scaledFont(.title2, weight: .bold)
      Picker("Version", selection: $revision) {
        ForEach(asset.revisions.reversed(), id: \.self) { digest in
          let date = asset.savedAt?[digest].map { display.dateStyle.format($0) } ?? "Saved version"
          let suffix = digest == asset.current ? " (current)" : ""
          Text(date + " · " + String(digest.prefix(10)) + suffix).tag(digest)
        }
      }.workspacePicker()
      ScrollView { RevisionDocument(asset: asset, digest: revision).id(revision) }
      Text(
        "Restoring also restores the name “\(asset.revisionNames?[revision] ?? asset.name)”. Tracked folders, including imported originals, follow name changes."
      ).scaledFont(.callout).foregroundStyle(Palette.detail)
      HStack {
        Spacer()
        Button("Close") { selected = nil }.keyboardShortcut(.cancelAction)
        Button("Restore version") {
          selected = nil
          model.restore(asset, revision)
        }.buttonStyle(HarnexitButtonStyle(primary: true)).disabled(revision == asset.current)
      }
    }.padding(20).workspaceSheet()
  }

  func details(_ asset: Asset) -> some View {
    let groups = (model.library?.profiles ?? [:]).filter { $0.value.contains(asset.id) }.keys
      .sorted()
    let paths = Dictionary(
      grouping: model.installations.flatMap { row in
        row.skills.filter { $0.name == asset.name }.map { ($0.id, row.harness.rawValue) }
      }, by: { $0.0 })
    return ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        Text(asset.name).scaledFont(.largeTitle, weight: .bold).textSelection(.enabled)
        if let summary = asset.summary {
          Text(summary).foregroundStyle(Palette.detail).textSelection(.enabled)
        }
        if archived {
          Label(
            "Archived. Your revisions, projects and installed copies are preserved.",
            systemImage: "archivebox"
          ).scaledFont(.callout).foregroundStyle(Palette.detail)
          Button("Return to Active") {
            model.changeLibrary(done: "Skill returned to Active.") {
              try $0.archive(asset, archived: false)
            }
          }.buttonStyle(HarnexitButtonStyle(primary: true))
        }
        ActionRow {
          Button("Edit skill…") { model.edit(asset.name) }.buttonStyle(
            HarnexitButtonStyle(primary: !archived))
          Button("Rename skill…") {
            newName = asset.name
            renaming = asset
          }
          Menu {
            Section("Choose a destination") {
              ForEach(Harness.allCases) { h in
                Button(h.rawValue) { model.plan([asset.name], h, true) }
              }
            }
          } label: {
            Label("Sync to…", systemImage: "arrow.triangle.2.circlepath").dropdownLabel()
          }.fixedSize()
          manage(asset).fixedSize()
        }
        VStack(alignment: .leading, spacing: 12) {
          Label("Current version", systemImage: "clock.arrow.circlepath").scaledFont(.headline)
          if let date = asset.savedAt?[asset.current] {
            Text("Saved " + display.dateStyle.format(date)).scaledFont(.callout).foregroundStyle(
              Palette.detail)
          }
          ActionRow {
            Button("History (\(asset.revisions.count))") {
              revision = asset.current
              selected = asset
            }
            Text(String(asset.current.prefix(10))).font(display.pathFont).foregroundStyle(
              Palette.detail
            ).textSelection(.enabled)
          }
          Divider()
          DisclosureGroup("View SKILL.md") { RevisionDocument(asset: asset, digest: asset.current) }
        }.flowPanel()
        VStack(alignment: .leading, spacing: 12) {
          Label("Installed copies", systemImage: "desktopcomputer").scaledFont(.headline)
          if paths.isEmpty {
            Text("No copies found here. Choose Sync to… to install this skill.").foregroundStyle(
              Palette.detail)
          } else {
            Text("Saving a library edit leaves installed copies unchanged until you sync.")
              .scaledFont(.callout).foregroundStyle(Palette.detail)
            ForEach(paths.keys.sorted(), id: \.self) { path in
              Divider()
              Text((paths[path] ?? []).map { $0.1 }.joined(separator: ", ")).scaledFont(
                .body, weight: .medium)
              Text(path).font(display.pathFont).foregroundStyle(Palette.detail).textSelection(
                .enabled)
            }
          }
        }.flowPanel()
        VStack(alignment: .leading, spacing: 10) {
          Label("Projects", systemImage: "folder").scaledFont(.headline)
          Text(
            groups.isEmpty ? "This skill isn’t in a project yet." : groups.joined(separator: ", ")
          ).foregroundStyle(Palette.detail)
          Button("Open Projects", action: projects)
        }.flowPanel()
      }.padding(24).frame(maxWidth: 860, alignment: .leading).frame(
        maxWidth: .infinity, alignment: .leading)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func uninstallButtons(_ installedName: String, currentName: String) -> some View {
    let state = model.library
    return ForEach(SkillRoot.allCases, id: \.self) { root in
      let key = root.rawValue + "/" + installedName
      if state?.ownedCopies?.contains(key) == true, let digest = state?.deployments[key] {
        let action = installedName == currentName ? "Uninstall" : "Uninstall " + installedName
        Button(action + " from " + root.rawValue + "…") {
          operation = LibraryOperation(
            title: "Uninstall " + installedName + " from " + root.rawValue + "?",
            detail: "Deletes the folder " + root.rawValue + "/skills/" + installedName
              + ". Harnexit only does this if nobody edited the copy since Harnexit installed it."
              + " Your library stays unchanged.",
            confirm: "Uninstall", undoable: false
          ) {
            model.changeLibrary(
              done: "Uninstalled " + installedName + " from " + root.rawValue + "."
            ) {
              try $0.removeCopy(name: installedName, root: root, expected: digest)
            }
          }
        }.help("Delete the copy Harnexit installed in this folder.")
      }
    }
  }

  func manage(_ asset: Asset) -> some View {
    let state = model.library
    let prunable = state?.prunableRevisions(of: asset) ?? []
    let projects = (state?.profiles ?? [:]).filter { $0.value.contains(asset.id) }.keys.sorted()
    let previous = Set((asset.revisionNames ?? [:]).values).subtracting(
      (state?.assets ?? []).map(\.name))
    let names = [asset.name] + previous.sorted()
    let installed = names.flatMap { name in
      SkillRoot.allCases.compactMap { root -> String? in
        guard state?.deployments[root.rawValue + "/" + name] != nil else { return nil }
        return root.rawValue + "/skills/" + name
      }
    }
    return Menu {
      if !archived {
        Button("Archive skill") {
          model.changeLibrary(done: "Skill archived. Find it in Archived.") {
            try $0.archive(asset, archived: true)
          }
        }
        Divider()
      }
      ForEach(names, id: \.self) { installedName in
        uninstallButtons(installedName, currentName: asset.name)
      }
      Button(prunable.isEmpty ? "Prune old revisions (nothing to prune)" : "Prune old revisions…") {
        let dates = prunable.compactMap { asset.savedAt?[$0] }.sorted()
        let range =
          dates.isEmpty
          ? ""
          : " Saved between " + display.dateStyle.format(dates.first!) + " and "
            + display.dateStyle.format(dates.last!) + "."
        let kept = asset.revisions.count - prunable.count
        operation = LibraryOperation(
          title: "Delete \(prunable.count) old revision\(prunable.count == 1 ? "" : "s") of "
            + asset.name + "?",
          detail: "Permanently deletes older saved versions of this skill." + range
            + " Keeps \(kept): the current revision and any revision installed in a harness."
            + " This can't be undone. To keep the full history, export a backup first.",
          confirm: "Delete \(prunable.count) revision\(prunable.count == 1 ? "" : "s")",
          undoable: false, offerBackup: true
        ) {
          model.changeLibrary(
            done: "Deleted \(prunable.count) old revision\(prunable.count == 1 ? "" : "s") of "
              + asset.name + "."
          ) { try $0.prune(asset) }
        }
      }
      .disabled(prunable.isEmpty)
      .help("Delete older saved versions. Keeps the current and installed revisions.")
      Divider()
      Button("Move to Trash…") {
        var detail = "Removes " + asset.name + " from your library and from "
        detail +=
          projects.isEmpty
          ? "no projects." : "the projects " + projects.joined(separator: ", ") + "."
        if !installed.isEmpty {
          detail +=
            " Installed copies stay on disk at "
            + installed.joined(separator: ", ")
            + "."
        }
        detail +=
          " Its \(asset.revisions.count) saved revision\(asset.revisions.count == 1 ? "" : "s")"
          + " are kept. Restore it from Trash in the sidebar to undo."
        operation = LibraryOperation(
          title: "Move " + asset.name + " to Trash?", detail: detail, confirm: "Move to Trash",
          undoable: true
        ) {
          model.moveToTrash(asset)
        }
      }.help("Remove this skill from the library. You can restore it from Trash.")
    } label: {
      Label("Manage", systemImage: "slider.horizontal.3").font(display.font(.body)).dropdownLabel()
    }
  }

  func exportBackup() {
    guard let home = model.home, let dest = folder(title: "Export backup here") else { return }
    model.run {
      try Library(home: home).backup(to: dest)
    } done: {
      model.message = "Exported " + $0 + ". You can prune now."
    }
  }
}
