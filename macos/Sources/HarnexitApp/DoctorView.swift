import AppKit
import HarnexitKit
import SwiftUI
import UniformTypeIdentifiers

struct DoctorView: View {
  @EnvironmentObject var model: Model
  @ViewState private var report: WorkspaceDoctor?
  @ViewState private var failure = false
  @ViewState private var category: WorkspaceDoctor.Category?
  @ViewState private var backup = ""
  @ViewState private var checking = false
  @ViewState private var limit = 50

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Label("Workspace Doctor", systemImage: "stethoscope").scaledFont(.title, weight: .bold)
          Spacer()
          Button("Scan again") { model.refresh(localOnly: true) }.disabled(model.busy)
        }
        Text(
          "Local checks only. Review findings before editing. No files are changed or sent to a service."
        ).foregroundStyle(Palette.detail)
        if let report {
          overview(report)
          if !report.managed.isEmpty { managed(report.managed) }
          backupPanel
          findings(report)
        } else if failure {
          Label(
            "Scan stopped. Check folder access or scan again.",
            systemImage: "exclamationmark.triangle")
        } else {
          ProgressView("Checking workspace…")
        }
      }.padding(24).frame(maxWidth: 980, alignment: .leading).frame(maxWidth: .infinity)
    }.task(id: model.contextVersion) { await scan() }
  }

  func overview(_ report: WorkspaceDoctor) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Label(
        report.findings.isEmpty
          ? "No findings in checked files"
          : plural(report.findings.count, "finding") + " to review",
        systemImage: report.findings.isEmpty
          ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
      )
      .scaledFont(.headline).foregroundStyle(
        report.findings.isEmpty ? Palette.added : Palette.warningInk)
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
    let rows = report.findings.filter { category == nil || $0.category == category }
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
      ForEach(rows.prefix(limit), id: \.self) { item in
        VStack(alignment: .leading, spacing: 7) {
          HStack {
            Text(item.category.rawValue).scaledFont(.headline)
            Spacer()
            if item.category != .skipped && ContextShare.editable(item.path) {
              Button("Review file…") { model.editFile(item.path) }.disabled(model.busy)
            }
          }
          Text(item.path).font(.system(.body, design: .monospaced))
          if !item.detail.isEmpty { Text(item.detail).bold() }
          Text(item.category.advice).foregroundStyle(Palette.detail)
        }.flowPanel()
      }
      if rows.count > limit { Button("Show more") { limit += 50 } }
    }
  }
  func scan() async {
    guard let home = model.home, let context = model.context else {
      failure = true
      return
    }
    let rows = model.installations
    report = nil
    failure = false
    category = nil
    limit = 50
    let task = Task.detached(priority: .userInitiated) {
      try WorkspaceDoctor.scan(home: home, installations: rows, context: context)
    }
    model.doctorTask = task
    defer { if model.doctorTask == task { model.doctorTask = nil } }
    do {
      let result = try await withTaskCancellationHandler {
        try await task.value
      } onCancel: {
        task.cancel()
      }
      try Task.checkCancellation()
      report = result
    } catch { if !Task.isCancelled { failure = true } }
  }
}
