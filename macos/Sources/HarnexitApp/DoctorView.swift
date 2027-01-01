import AppKit
import HarnexitKit
import SwiftUI
import UniformTypeIdentifiers

struct DoctorView: View {
  @EnvironmentObject var model: Model
  @ViewState private var repairs = false
  @ViewState private var comparison: HealthComparison?
  @ViewState private var category: WorkspaceDoctor.Category?
  @ViewState private var backup = ""
  @ViewState private var checking = false
  @ViewState private var limit = 50

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Label("Workspace Health", systemImage: SectionID.doctor.icon).scaledFont(
            .title, weight: .bold)
          Spacer()
          Button("Scan again") { model.refresh(localOnly: true) }.disabled(
            model.busy || model.doctorTask != nil)
        }
        Text(
          "Local checks only. Review findings before editing. No files are changed or sent to a service."
        ).foregroundStyle(Palette.detail)
        Button(
          model.repairSession == nil ? "Export report or prepare AI repairs…" : "Resume AI repairs…"
        ) { repairs = true }
        .disabled(model.busy || (model.healthReport == nil && model.repairSession == nil))
        .sheet(isPresented: $repairs) {
          RepairsView(initialCategory: category).environmentObject(model)
        }
        if let report = model.healthReport {
          overview(report)
          findings(report)
          if !report.managed.isEmpty { managed(report.managed) }
          backupPanel
        } else if let failure = model.healthProblem {
          Label(
            failure,
            systemImage: "exclamationmark.triangle")
        } else {
          ProgressView("Checking workspace…")
        }
      }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }.onChange(of: model.contextVersion) { _, _ in
      category = nil
      limit = 50
      comparison = nil
    }.sheet(item: $comparison) { HealthComparisonView(pair: $0) }
  }

  func overview(_ report: WorkspaceDoctor) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Label(model.healthStatus, systemImage: model.healthIcon).scaledFont(.headline)
        .foregroundStyle(model.healthColor)
      if !report.findings.isEmpty {
        HStack(spacing: 16) {
          ForEach(WorkspaceDoctor.Priority.allCases, id: \.self) { priority in
            let count = report.findings.filter { $0.category.priority == priority }.count
            Label(priority.label + " · \(count)", systemImage: priority.icon).foregroundStyle(
              count > 0 ? priority.color : Palette.detail)
          }
        }
      }
      Text(
        "\(report.skills) skill locations  ·  \(report.inspected) text files checked  ·  \(report.servers) MCP entries"
      )
      Text(
        "Checks known agent files and skill manifests, including simple relative Markdown links. Limits are 1 MiB per file, 64 MiB total, 20,000 paths and 2,000 links. A pattern check can miss secrets."
      ).scaledFont(.caption).foregroundStyle(Palette.detail)
      Button("Export counts only…") {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Harnexit-diagnostics.txt"
        if panel.runModal() == .OK, let url = panel.url {
          do { try report.summary.write(to: url, atomically: true, encoding: .utf8) } catch {
            model.error = "Could not save the report. Choose a writable folder."
          }
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading).flowPanel()
  }
  /// Read only: these files belong to the Mac's administrator.
  func managed(_ files: [ManagedSettings.File]) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Managed by your organization", systemImage: "building.columns").scaledFont(.headline)
      Text(
        "An administrator installed these for every account on this Mac. They take precedence over user and project settings. Harnexit only reads them and shows setting names, not values."
      ).scaledFont(.callout).foregroundStyle(Palette.detail)
      ForEach(files) { file in
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Text(file.label).bold()
            Text(file.readers.map(\.rawValue).joined(separator: ", "))
              .foregroundStyle(Palette.detail)
            Spacer()
            Button("Show in Finder") {
              NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
            }
          }
          Text(file.path).font(.system(.body, design: .monospaced))
          Text(file.detail).scaledFont(.callout)
          Text(file.note).scaledFont(.caption).foregroundStyle(Palette.detail)
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading).flowPanel()
  }
  var backupPanel: some View {
    HStack {
      VStack(alignment: .leading) {
        Text("Library backup").scaledFont(.headline)
        Text(
          backup.isEmpty
            ? "Choose an exported backup to check its manifest and saved revisions." : backup
        )
        .scaledFont(.callout).foregroundStyle(Palette.detail)
      }
      Spacer()
      if checking { ProgressView().controlSize(.small) }
      Button("Verify backup…") {
        guard let source = folder(title: "Choose an exported Harnexit backup") else { return }
        checking = true
        Task {
          let count = await Task.detached { try? Library.verifyBackup(at: source) }.value
          backup =
            count.map { "Selected export verified. " + plural($0, "skill") + " in the backup." }
            ?? "Unable to verify this export. Check access or choose another backup."
          checking = false
        }
      }.disabled(checking)
    }.flowPanel()
  }
  func findings(_ report: WorkspaceDoctor) -> some View {
    let rows = report.findings.filter {
      !model.dismissedFindings.contains($0) && (category == nil || $0.category == category)
    }
    return LazyVStack(alignment: .leading, spacing: 12) {
      if !report.findings.isEmpty {
        Picker("Show", selection: $category) {
          Text("All findings").tag(WorkspaceDoctor.Category?.none)
          ForEach(WorkspaceDoctor.Category.allCases, id: \.self) { kind in
            Text(kind.rawValue + " (\(report.findings.filter { $0.category == kind }.count))").tag(
              Optional(kind))
          }
        }.frame(maxWidth: 380).onChange(of: category) { _, _ in limit = 50 }
      }
      if !model.dismissedFindings.isEmpty {
        Button("Restore dismissed findings (\(model.dismissedFindings.count))") {
          model.dismissedFindings.removeAll()
        }
      }
      ForEach(rows.prefix(limit), id: \.self) { item in
        VStack(alignment: .leading, spacing: 7) {
          HStack {
            Label(item.category.rawValue, systemImage: item.category.priority.icon).scaledFont(
              .headline)
            Text(item.category.priority.label).foregroundStyle(item.category.priority.color)
            Spacer()
            Button("Dismiss") { model.dismissedFindings.insert(item) }.help(
              "Hide this finding while this workspace stays open. Counts stay unchanged.")
          }
          Text(item.path).font(.system(.body, design: .monospaced))
          if !item.detail.isEmpty { Text(item.detail).bold() }
          Text(item.category.impact)
          Text(item.category.advice).foregroundStyle(Palette.detail)
          ActionRow {
            if item.category != .skipped && !(item.category == .missing && item.detail.isEmpty)
              && ContextShare.editable(item.path)
            {
              Button("Open file…") { model.editFile(item.path) }.disabled(model.busy)
            }
            if item.category == .duplicate || item.category == .override {
              Button("Compare versions…") {
                if let home = model.home {
                  comparison = HealthComparison(home: home, item: item, findings: report.findings)
                }
              }
            }
          }
        }.flowPanel()
      }
      if rows.count > limit { Button("Show more") { limit += 50 } }
    }
  }
}

struct HealthComparison: Identifiable {
  let home: URL
  let id: String
  let alternatives: [String]

  init(home: URL, item: WorkspaceDoctor.Finding, findings: [WorkspaceDoctor.Finding]) {
    self.home = home
    id = item.path
    if item.category == .override {
      alternatives = [String(item.path.dropLast("AGENTS.md".count)) + "AGENTS.override.md"]
    } else {
      func name(_ path: String) -> String? {
        path.split(separator: "/").dropLast().last?.lowercased()
      }
      alternatives = findings.filter {
        $0.category == .duplicate && $0.path != item.path && name($0.path) == name(item.path)
      }.map(\.path)
    }
  }
}

struct HealthComparisonView: View {
  let pair: HealthComparison
  @Environment(\.dismiss) private var dismiss
  @ViewState private var choice = 0
  @ViewState private var contents: [String] = []

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Compare versions").scaledFont(.title2, weight: .bold)
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      if pair.alternatives.indices.contains(choice) {
        if pair.alternatives.count > 1 {
          Picker("Compare with", selection: $choice) {
            ForEach(pair.alternatives.indices, id: \.self) { i in Text(pair.alternatives[i]).tag(i)
            }
          }
        }
        let paths = [pair.id, pair.alternatives[choice]]
        HStack(alignment: .top, spacing: 12) {
          ForEach(paths.indices, id: \.self) { i in
            VStack(alignment: .leading) {
              Text(paths[i]).bold().textSelection(.enabled)
              if contents.indices.contains(i) {
                ScrollView {
                  Text(verbatim: revealingHidden(contents[i])).codePreview().textSelection(.enabled)
                    .frame(
                      maxWidth: .infinity, alignment: .leading)
                }
              } else {
                ProgressView()
              }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          }
        }.task(id: paths) {
          contents = []
          let root = pair.home
          let result = await Task.detached {
            paths.map { path in
              (try? ContextShare.read(home: root, path: path))
                ?? "Unable to read this file. Check access and scan again."
            }
          }.value
          if !Task.isCancelled { contents = result }
        }
      } else {
        Text("No other copy is available. Scan again.")
      }
    }.padding(20).frame(width: 760, height: 480).workspaceSurface()
  }
}
