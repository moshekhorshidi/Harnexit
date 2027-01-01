import AppKit
import HarnexitKit
import SwiftUI
import UniformTypeIdentifiers

struct RepairMatches {
  let eligible: [String]
  let paths: [String]
  let findings: Set<WorkspaceDoctor.Finding>
  let labels: [String: String]

  init(_ report: WorkspaceDoctor, query: String, category: WorkspaceDoctor.Category?) {
    // Compute eligibility from the complete scan. Filtering must never hide an exclusion.
    let all = report.repairPaths
    let matches = report.findings.filter {
      (category == nil || category == $0.category) && $0.path.matchesSearch(query)
    }
    let grouped = Dictionary(grouping: matches, by: \.path)
    eligible = all
    paths = all.filter { grouped[$0] != nil }
    findings = Set(matches)
    labels = grouped.mapValues { rows in
      let categories = Set(rows.map(\.category))
      return WorkspaceDoctor.Category.allCases.filter(categories.contains).map(\.rawValue).joined(
        separator: " · ")
    }
  }
}

struct RepairsView: View {
  @EnvironmentObject var model: Model
  @Environment(\.dismiss) var dismiss
  @ViewState private var selected = Set<String>()
  @ViewState private var review: RepairSession.Review?
  @ViewState private var message = ""
  @ViewState private var confirm = false
  @ViewState private var ending = false
  @ViewState private var showingLimits = false
  @ViewState private var displayedReport: WorkspaceDoctor?
  @FocusState private var searchFocused: Bool
  @ViewState private var notes = [WorkspaceDoctor.RepairNote]()
  private enum Scope { case all, matches, selection }
  @ViewState private var query = ""
  @ViewState private var category: WorkspaceDoctor.Category?
  @ViewState private var scope: Scope
  @ViewState private var stagedQuery = ""

  init(initialCategory: WorkspaceDoctor.Category? = nil) {
    _category = ViewState(initialValue: initialCategory)
    _scope = ViewState(initialValue: initialCategory == nil ? .all : .matches)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if displayedReport != nil {
        HStack {
          Button {
            displayedReport = nil
            message = ""
          } label: {
            Label("Back to files", systemImage: "chevron.left")
          }.keyboardShortcut(.cancelAction).buttonStyle(.borderless)
          Spacer()
          Text("Health report").scaledFont(.title2, weight: .bold)
        }
      } else {
        HStack {
          Text("AI Repair Workspace").scaledFont(.title2, weight: .bold)
          Spacer()
          if let home = model.repairSession?.home ?? model.home {
            Menu {
              Button("Workspace folder") { openFolder(home) }
              if let session = model.repairSession {
                Button("Temporary repair copies") { openFolder(session.folder) }
              }
              Button("File backups") {
                message = ""
                model.run(
                  { try ContextShare.backupFolder(home: home) }, label: "Find file backups",
                  failed: { message = $0 }
                ) { folder in
                  if let folder {
                    openFolder(folder)
                  } else {
                    message =
                      "No file backups yet. Applying a repair saves the previous version here."
                  }
                }
              }
            } label: {
              Label("Finder", systemImage: "folder")
            }.fixedSize().controlSize(.large)
          }
          if model.repairSession == nil, let report = model.healthReport {
            Button {
              message = ""
              let matches = RepairMatches(report, query: query, category: category)
              scope = category == nil && query.isEmpty ? .all : .matches
              displayedReport = report
              loadNotes(report, matches)
            } label: {
              Label("View report", systemImage: "doc.text")
            }.buttonStyle(.bordered).controlSize(.large)
          } else {
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
          }
        }
      }
      if !message.isEmpty { Text(message).foregroundStyle(Palette.detail).textSelection(.enabled) }
      if let review, let session = model.repairSession {
        reviewPanel(session, review)
      } else if let report = displayedReport {
        reportPanel(report, RepairMatches(report, query: query, category: category))
      } else if let session = model.repairSession {
        if session.home == model.home {
          TextField("Filter staged files by path or copy name", text: $stagedQuery).workspaceField()
        }
        ScrollView { active(session) }
        Divider()
        HStack {
          Text(
            "Done keeps temporary files. Ending the session or quitting removes them and clears Undo. Backups stay in Finder → File backups."
          ).foregroundStyle(Palette.detail)
          Button("End session…", role: .destructive) { ending = true }
            .confirmationDialog(
              "Remove the temporary copies and end this session?", isPresented: $ending
            ) {
              Button("End session", role: .destructive) {
                model.run(
                  { try session.discard() }, label: "End repair session", failed: { message = $0 }
                ) {
                  model.repairSession = nil
                  model.repairReceipts.removeAll()
                  message = "Session ended."
                }
              }
            }
        }
      } else if let report = model.healthReport, let home = model.home {
        setup(report, home)
      } else {
        Text(model.healthProblem ?? "Checking workspace…")
      }
    }.padding(22).frame(width: 728, height: 566).workspaceSurface()
      .disabled(model.busy).interactiveDismissDisabled(model.busy)
      .onChange(of: model.home) { _, _ in
        selected.removeAll()
        displayedReport = nil
        notes = []
      }
  }

  private func openFolder(_ folder: URL) {
    message = NSWorkspace.shared.open(folder) ? "" : "Couldn't open this folder in Finder."
  }

  func setup(_ report: WorkspaceDoctor, _ home: URL) -> some View {
    let matches = RepairMatches(report, query: query, category: category)
    let filtered = category != nil || !query.isEmpty
    let visible = Set(matches.paths)
    let hidden = selected.subtracting(visible).count
    let commonLabel = matches.paths.first.flatMap { matches.labels[$0] }.flatMap { label in
      matches.paths.allSatisfy { matches.labels[$0] == label } ? label : nil
    }
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 12) {
        HStack(spacing: 7) {
          Image(systemName: "magnifyingglass").foregroundStyle(Palette.detail)
          TextField("Search skills or paths", text: $query).textFieldStyle(.plain)
            .focused($searchFocused).accessibilityLabel("Search skills or paths")
          if !query.isEmpty {
            Button {
              query = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain).accessibilityLabel("Clear search")
          }
        }.padding(.horizontal, 10).frame(minHeight: 34)
          .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
          .overlay(
            RoundedRectangle(cornerRadius: 8).strokeBorder(
              searchFocused ? Palette.accent : Palette.border, lineWidth: searchFocused ? 2 : 1))
        Menu {
          Picker("Finding type", selection: $category) {
            Text("All categories").tag(WorkspaceDoctor.Category?.none)
            ForEach(WorkspaceDoctor.Category.allCases, id: \.self) { kind in
              Text(kind.rawValue).tag(Optional(kind))
            }
          }.pickerStyle(.inline)
        } label: {
          Label(category?.rawValue ?? "Filter", systemImage: "line.3.horizontal.decrease.circle")
            .lineLimit(1)
        }.fixedSize().controlSize(.large)
      }
      HStack {
        Text(filtered ? "\(visible.count) matching files" : "\(visible.count) eligible files")
          .scaledFont(.callout, weight: .semibold).foregroundStyle(Palette.detail)
        Button {
          showingLimits.toggle()
        } label: {
          Image(systemName: "info.circle")
        }
        .buttonStyle(.plain).accessibilityLabel("File eligibility and size limits")
        .popover(isPresented: $showingLimits) {
          Text(
            "Only scanned text files up to 256 KiB each and 64 MiB total can be copied. Files with suspected secrets or incomplete checks stay out. The full report includes all findings."
          )
          .padding().frame(width: 320)
        }
        if let commonLabel, category == nil {
          Text("· " + commonLabel).scaledFont(.callout).foregroundStyle(Palette.detail).lineLimit(1)
        }
        Spacer()
        if filtered {
          Button("Reset filters") {
            query = ""
            category = nil
          }.buttonStyle(.borderless)
        }
        if !visible.isEmpty {
          if visible.isSubset(of: selected) {
            Button(filtered ? "Deselect matches" : "Deselect all") { selected.subtract(visible) }
              .buttonStyle(.borderless)
          } else {
            Button(filtered ? "Select all matches" : "Select all") { selected.formUnion(visible) }
              .buttonStyle(.borderless)
          }
        }
      }.padding(.top, 4)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          if matches.paths.isEmpty {
            Text(
              filtered
                ? "No eligible files match. Try another search or reset filters."
                : "No eligible files. View the report to review all findings."
            )
            .foregroundStyle(Palette.detail).padding()
          }
          ForEach(matches.paths, id: \.self) { path in
            fileRow(path, label: matches.labels[path] ?? "", showLabel: commonLabel == nil)
              .contextMenu {
                Button("Show original in Finder") {
                  NSWorkspace.shared.activateFileViewerSelecting([home.appendingPathComponent(path)]
                  )
                }
              }
            if path != matches.paths.last { Divider().padding(.leading, 38) }
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(maxHeight: .infinity)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .id(matches.paths.first)
      HStack(spacing: 12) {
        if selected.isEmpty {
          Text("Originals stay unchanged until you apply a fix.").foregroundStyle(Palette.detail)
            .scaledFont(.callout)
        } else {
          Text(
            hidden == 0
              ? "\(selected.count) selected" : "\(selected.count) selected · \(hidden) hidden"
          )
          .foregroundStyle(hidden == 0 ? Palette.ink : Palette.warningInk).scaledFont(.callout)
          if filtered { Button("Clear all") { selected.removeAll() }.buttonStyle(.borderless) }
        }
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).controlSize(.large)
        Button("Prepare copies") {
          let selection = selected
          message = ""
          model.run(
            { try RepairSession(home: home, report: report, selected: selection) },
            label: "Prepare repair copies", failed: { message = $0 }
          ) { session in
            stagedQuery = ""
            model.repairSession = session
            selected.removeAll()
          }
        }.buttonStyle(HarnexitButtonStyle(primary: true)).disabled(
          selected.isEmpty || !selected.isSubset(of: Set(matches.eligible)))
      }.padding(.top, 4)
    }.onChange(of: matches.eligible, initial: true) { _, current in
      selected.formIntersection(current)
    }
  }

  private func fileRow(_ path: String, label: String, showLabel: Bool) -> some View {
    let file = path as NSString
    let folder = file.deletingLastPathComponent
    let skill = file.lastPathComponent == "SKILL.md" && !folder.isEmpty
    let name = skill ? (folder as NSString).lastPathComponent : file.lastPathComponent
    let location = skill ? (folder as NSString).deletingLastPathComponent : folder
    return Toggle(
      isOn: Binding(
        get: { selected.contains(path) },
        set: { on in
          if on { selected.insert(path) } else { selected.remove(path) }
        })
    ) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: name).scaledFont(.body, weight: .semibold).lineLimit(1).truncationMode(
            .middle)
          if !location.isEmpty {
            Text(verbatim: location).scaledFont(.callout).foregroundStyle(Palette.detail)
              .lineLimit(1).truncationMode(.middle)
          }
        }.layoutPriority(1)
        Spacer(minLength: 0)
        if showLabel {
          Text(label).scaledFont(.callout).foregroundStyle(Palette.detail)
            .multilineTextAlignment(.trailing).frame(maxWidth: 210, alignment: .trailing)
        }
      }.padding(.leading, 6).contentShape(Rectangle())
    }.toggleStyle(.checkbox).padding(.horizontal, 14).padding(.vertical, 10)
      .background(selected.contains(path) ? Palette.change : Color.clear)
      .accessibilityLabel(Text(verbatim: path + ", " + label)).help(path)
  }

  private func includedFindings(_ report: WorkspaceDoctor, _ matches: RepairMatches) -> Set<
    WorkspaceDoctor.Finding
  >? {
    switch scope {
    case .all: return nil
    case .matches: return matches.findings
    case .selection: return Set(report.findings.filter { selected.contains($0.path) })
    }
  }

  private func loadNotes(_ report: WorkspaceDoctor, _ matches: RepairMatches) {
    let included = includedFindings(report, matches)
    notes = []
    model.run(
      { report.repairNotes(including: included) }, label: "Prepare health report",
      done: { notes = $0 })
  }

  private func reportPanel(_ report: WorkspaceDoctor, _ matches: RepairMatches) -> some View {
    let included = includedFindings(report, matches)
    return VStack(alignment: .leading, spacing: 12) {
      HStack {
        if query.isEmpty && category == nil && selected.isEmpty {
          Text("\(report.findings.count) findings").scaledFont(.headline)
        } else {
          Picker("Show", selection: $scope) {
            Text("All findings (\(report.findings.count))").tag(Scope.all)
            if !query.isEmpty || category != nil {
              Text("Filtered (\(matches.findings.count))").tag(Scope.matches)
            }
            if !selected.isEmpty { Text("Selected files (\(selected.count))").tag(Scope.selection) }
          }.workspacePicker().fixedSize()
        }
        Spacer()
        Menu("Export…") {
          Button("Markdown…") { makeReport(report, included, json: false) }
          Button("JSON…") { makeReport(report, included, json: true) }
        }.fixedSize().disabled(notes.isEmpty)
      }.onChange(of: scope) { _, _ in
        message = ""
        loadNotes(report, matches)
      }
      Text("Reports show paths and guidance only. Check names before sharing.")
        .scaledFont(.callout).foregroundStyle(Palette.detail)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          if notes.isEmpty && !model.busy { Text("No findings in this report.") }
          ForEach(notes.indices, id: \.self) { index in
            let note = notes[index]
            VStack(alignment: .leading, spacing: 6) {
              Text(note.priority + " · " + note.finding).scaledFont(.headline)
              Text(verbatim: note.file).font(.system(.callout, design: .monospaced))
              Text(note.impact).foregroundStyle(Palette.detail)
              Text(note.action)
            }.textSelection(.enabled).flowPanel()
          }
        }
      }.id(scope)
    }
  }

  func makeReport(_ report: WorkspaceDoctor, _ included: Set<WorkspaceDoctor.Finding>?, json: Bool)
  {
    message = ""
    model.run(
      { try report.repairReport(json: json, including: included) }, label: "Prepare health report",
      failed: { message = $0 },
      done: { text in
        let panel = NSSavePanel()
        panel.nameFieldStringValue = json ? "Workspace-Health.json" : "Workspace-Health.md"
        panel.allowedContentTypes = [json ? .json : UTType(filenameExtension: "md") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
          try Data(text.utf8).write(to: url, options: .withoutOverwriting)
          message = "Report exported."
        } catch { message = "Could not export the report. Choose a new name in a writable folder." }
      })
  }

  func active(_ session: RepairSession) -> some View {
    LazyVStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 8) {
        Text("1. Share only the copies").scaledFont(.headline)
        Text(
          "Review the numbered .txt files first. Secret checks can miss sensitive data. Nothing is sent automatically."
        )
        Text(
          "Use a separate AI chat without filesystem tools, or a sandbox with access only to this folder. A folder alone cannot restrict an agent."
        ).foregroundStyle(Palette.warningInk)
        ActionRow {
          Button("Show copies in Finder") { openFolder(session.folder) }
          Button("Copy AI instructions") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(session.prompt, forType: .string)
            message =
              "Instructions and selected findings copied. Attach only the reviewed text copies."
          }
        }
      }.flowPanel()
      Text("2. Paste a complete replacement or review an edited copy").scaledFont(.headline)
      Text(
        "Paste only the file contents, without code fences or explanations. Extra files and deletions are ignored."
      ).foregroundStyle(Palette.detail)
      if session.home == model.home {
        if let report = model.healthReport {
          Text(
            "Workspace findings · Before \(session.initialFindings) · Now \(report.findings.count) · Applied \(model.repairReceipts.count) files"
          ).bold()
        } else {
          Text(model.healthStatus)
        }
        let files = session.files.filter {
          $0.id.matchesSearch(stagedQuery) || $0.copy.matchesSearch(stagedQuery)
        }
        Text("Showing \(files.count) of \(session.files.count) files").foregroundStyle(
          Palette.detail)
        ForEach(files) { file in
          HStack {
            VStack(alignment: .leading) {
              Text("Copy: " + file.copy).bold()
              Text(verbatim: "Original: " + file.id).font(.system(.callout, design: .monospaced))
                .textSelection(
                  .enabled)
            }
            Spacer()
            Menu("Show in Finder") {
              Button("Original file") {
                NSWorkspace.shared.activateFileViewerSelecting([
                  session.home.appendingPathComponent(file.id)
                ])
              }
              Button("Temporary copy") {
                NSWorkspace.shared.activateFileViewerSelecting([
                  session.folder.appendingPathComponent(file.copy)
                ])
              }
              if let receipt = model.repairReceipts[file.id] {
                Button("Backup before repair") {
                  NSWorkspace.shared.activateFileViewerSelecting([
                    session.home.appendingPathComponent(receipt.backup)
                  ])
                }
              }
            }.fixedSize()
            if let receipt = model.repairReceipts[file.id] {
              Button("Undo") {
                model.run(
                  { try session.undo(receipt) }, label: "Undo repair", failed: { message = $0 }
                ) {
                  model.repairReceipts[file.id] = nil
                  message = "Original restored. Checking workspace health."
                  model.refresh(localOnly: true)
                }
              }
            } else {
              Button("Paste and review…") {
                guard let text = NSPasteboard.general.string(forType: .string) else {
                  message = "Copy the proposed file text first."
                  return
                }
                message = ""
                model.run(
                  { try session.review(file.id, pasted: text) }, label: "Review pasted text",
                  failed: { message = $0 }
                ) { review = $0 }
              }
              Button("Review copy…") {
                message = ""
                model.run(
                  { try session.review(file.id) }, label: "Review repair", failed: { message = $0 }
                ) { review = $0 }
              }
            }
          }.flowPanel()
        }
      } else {
        Text("Reopen the original workspace to review or undo changes.").bold()
        Text(session.home.path).textSelection(.enabled)
      }
    }
  }

  func reviewPanel(_ session: RepairSession, _ change: RepairSession.Review) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(verbatim: change.file.id).bold().textSelection(.enabled)
      Text(
        "Review every change, especially commands, permissions and server addresses. Format checks cannot verify behavior."
      ).foregroundStyle(Palette.detail)
      ScrollView { DiffText(text: change.diff) }
      HStack {
        Button("Back to files") {
          review = nil
          message = ""
        }
        Spacer()
        Button("Apply this file…") { confirm = true }.buttonStyle(
          HarnexitButtonStyle(primary: true)
        )
        .disabled(session.home != model.home)
        .confirmationDialog("Back up and replace this file?", isPresented: $confirm) {
          Button("Back up and apply") {
            model.run(
              { try session.apply(change) }, label: "Apply reviewed repair",
              failed: { message = $0 }
            ) { receipt in
              model.repairReceipts[change.file.id] = receipt
              review = nil
              message = "Saved with a backup. Checking workspace health."
              model.refresh(localOnly: true)
            }
          }
        } message: {
          Text(verbatim: change.file.id)
        }
      }
    }
  }
}
