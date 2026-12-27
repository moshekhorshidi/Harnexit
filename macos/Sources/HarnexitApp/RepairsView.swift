import AppKit
import HarnexitKit
import SwiftUI
import UniformTypeIdentifiers

struct RepairsView: View {
  @EnvironmentObject var model: Model
  @Environment(\.dismiss) var dismiss
  @ViewState private var selected = Set<String>()
  @ViewState private var review: RepairSession.Review?
  @ViewState private var message = ""
  @ViewState private var confirm = false
  @ViewState private var ending = false
  @ViewState private var preview = ""
  @ViewState private var limit = 50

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
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            if let session = model.repairSession {
              active(session)
            } else if let report = model.healthReport, let home = model.home {
              setup(report, home)
            } else {
              Text(model.healthProblem ?? "Checking workspace…")
            }
          }
        }
      }
    }.padding(22).frame(width: 728, height: 566).workspaceSurface()
      .disabled(model.busy).interactiveDismissDisabled(model.busy)
      .onChange(of: model.home) { _, _ in selected.removeAll() }
  }

  func setup(_ report: WorkspaceDoctor, _ home: URL) -> some View {
    let paths = report.repairPaths
    return VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 8) {
        Text("All findings (\(report.findings.count))").scaledFont(.headline)
        Text(
          "Reports include relative file names and guidance. Review names before sharing. File contents and matched text are omitted."
        ).foregroundStyle(Palette.detail)
        ActionRow {
          Button("Preview report") { makeReport(report, json: false, show: true) }
          Button("Export Markdown…") { makeReport(report, json: false) }
          Button("Export JSON…") { makeReport(report, json: true) }
        }
      }.flowPanel()
      Text("Choose files to repair").scaledFont(.headline)
      Text(
        "Only selected text files are copied. Suspected secrets, skipped files and unsupported formats stay out. Limit 25 files, 256 KiB each."
      ).foregroundStyle(Palette.detail)
      if paths.isEmpty { Text("No eligible files in this scan.") }
      ForEach(paths.prefix(limit), id: \.self) { path in
        Toggle(
          isOn: Binding(
            get: { selected.contains(path) },
            set: { on in
              if on { selected.insert(path) } else { selected.remove(path) }
            })
        ) {
          VStack(alignment: .leading) {
            Text(verbatim: path).font(.system(.body, design: .monospaced))
            Text(
              report.findings.filter { $0.path == path }.map { $0.category.rawValue }.joined(
                separator: " · ")
            ).foregroundStyle(Palette.detail)
          }
        }.disabled(selected.count >= 25 && !selected.contains(path))
      }
      if paths.count > limit { Button("Show more") { limit += 50 } }
      ActionRow {
        Button("Create repair workspace (\(selected.count))") {
          let selection = selected
          message = ""
          model.run(
            { try RepairSession(home: home, report: report, selected: selection) },
            label: "Prepare repair copies", failed: { message = $0 }
          ) { session in
            model.repairSession = session
            selected.removeAll()
          }
        }.buttonStyle(HarnexitButtonStyle(primary: true)).disabled(
          selected.isEmpty || !selected.isSubset(of: Set(paths)))
        Button("Clear selection") { selected.removeAll() }.disabled(selected.isEmpty)
      }
    }.onChange(of: paths, initial: true) { _, current in selected.formIntersection(current) }
  }

  func makeReport(_ report: WorkspaceDoctor, json: Bool, show: Bool = false) {
    message = ""
    model.run(
      { try report.repairReport(json: json) }, label: "Prepare health report",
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
    VStack(alignment: .leading, spacing: 12) {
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
        ForEach(session.files) { file in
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
      Text(
        "Done keeps this session open until you quit. Ending it removes the staged copies and session undo. Applied files and their backups remain."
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
