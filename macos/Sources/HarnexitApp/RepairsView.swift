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
  @ViewState private var preview = ""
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
      HStack {
        Label("AI Repair Workspace", systemImage: "wrench.and.screwdriver").scaledFont(
          .title2, weight: .bold)
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      if !message.isEmpty { Text(message).foregroundStyle(Palette.detail).textSelection(.enabled) }
      if let review, let session = model.repairSession {
        reviewPanel(session, review)
      } else if !preview.isEmpty {
        Button("Back to files") { preview = "" }
        ScrollView { Text(verbatim: preview).codePreview() }
      } else if let session = model.repairSession {
        if session.home == model.home {
          TextField("Filter staged files by path or copy name", text: $stagedQuery).workspaceField()
        }
        ScrollView { active(session) }
        Divider()
        HStack {
          Text(
            "Done keeps copies until you quit. Ending the session removes copies and undo history, but keeps backups."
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
      .onChange(of: model.home) { _, _ in selected.removeAll() }
  }

  func setup(_ report: WorkspaceDoctor, _ home: URL) -> some View {
    let matches = RepairMatches(report, query: query, category: category)
    let filtered = category != nil || !query.isEmpty
    let visible = Set(matches.paths)
    let hidden = selected.subtracting(visible).count
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        TextField("Search skill or file path", text: $query).workspaceField()
        Picker("Finding", selection: $category) {
          Text("All categories").tag(WorkspaceDoctor.Category?.none)
          ForEach(WorkspaceDoctor.Category.allCases, id: \.self) { kind in
            Text(kind.rawValue).tag(Optional(kind))
          }
        }.labelsHidden().workspacePicker().frame(maxWidth: 240)
        Button("Reset filters") {
          query = ""
          category = nil
        }.disabled(!filtered)
      }
      .onChange(of: query) { _, _ in scope = category == nil && query.isEmpty ? .all : .matches }
      .onChange(of: category) { _, _ in scope = category == nil && query.isEmpty ? .all : .matches }
      reportPanel(report, matches)
      HStack {
        Text("Repair files (\(visible.count) of \(matches.eligible.count))").scaledFont(.headline)
        Spacer()
        Button(filtered ? "Select all matches" : "Select all") { selected.formUnion(visible) }
          .disabled(visible.isSubset(of: selected))
        Button("Clear selection") { selected.removeAll() }.disabled(selected.isEmpty)
      }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 10) {
          if matches.paths.isEmpty {
            Text(
              filtered
                ? "No eligible files match these filters." : "No eligible files in this scan."
            )
            .foregroundStyle(Palette.detail)
          }
          ForEach(matches.paths, id: \.self) { path in
            Toggle(
              isOn: Binding(
                get: { selected.contains(path) },
                set: { on in
                  if on { selected.insert(path) } else { selected.remove(path) }
                })
            ) {
              VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: path).font(.system(.body, design: .monospaced))
                Text(matches.labels[path] ?? "").foregroundStyle(Palette.detail)
              }
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(maxHeight: .infinity)
        .id(matches.paths.first)
      Divider()
      Text(
        "256 KiB per file, 64 MiB total. Suspected secrets and incomplete checks stay out."
      )
      .scaledFont(.callout).foregroundStyle(Palette.detail)
      ActionRow {
        Button("Create repair workspace (\(selected.count))") {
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
        if hidden > 0 {
          Text("\(hidden) selected outside filters").foregroundStyle(Palette.warningInk)
        }
      }
    }.onChange(of: matches.eligible, initial: true) { _, current in
      selected.formIntersection(current)
    }
  }

  private func reportPanel(_ report: WorkspaceDoctor, _ matches: RepairMatches) -> some View {
    let included: Set<WorkspaceDoctor.Finding>?
    switch scope {
    case .all: included = nil
    case .matches: included = matches.findings
    case .selection: included = Set(report.findings.filter { selected.contains($0.path) })
    }
    return VStack(alignment: .leading, spacing: 8) {
      Picker("Report", selection: $scope) {
        Text("All findings (\(report.findings.count))").tag(Scope.all)
        Text("Filtered (\(matches.findings.count))").tag(Scope.matches)
        Text("Selected files (\(selected.count))").tag(Scope.selection)
      }.pickerStyle(.segmented)
      Text("Reports show paths and guidance only. Check names before sharing.")
        .scaledFont(.callout).foregroundStyle(Palette.detail)
      ActionRow {
        Button("Preview report") { makeReport(report, included, json: false, show: true) }
        Button("Export Markdown…") { makeReport(report, included, json: false) }
        Button("Export JSON…") { makeReport(report, included, json: true) }
      }.disabled((included?.count ?? report.findings.count) == 0)
    }.flowPanel()
  }

  func makeReport(
    _ report: WorkspaceDoctor, _ included: Set<WorkspaceDoctor.Finding>?, json: Bool,
    show: Bool = false
  ) {
    message = ""
    model.run(
      { try report.repairReport(json: json, including: included) }, label: "Prepare health report",
      failed: { message = $0 },
      done: { text in
        if show {
          preview = text
          return
        }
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
          Button("Show copies in Finder") { NSWorkspace.shared.open(session.folder) }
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
              Text(file.copy).bold()
              Text(verbatim: file.id).font(.system(.callout, design: .monospaced)).textSelection(
                .enabled)
            }
            Spacer()
            if let receipt = model.repairReceipts[file.id] {
              Button("Show backup") {
                NSWorkspace.shared.activateFileViewerSelecting([
                  session.home.appendingPathComponent(receipt.backup)
                ])
              }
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
