import HarnexitKit
import SwiftUI

struct MCPSyncSheet: View {
  let plan: MCPSync
  let refresh: () -> Void
  @EnvironmentObject var model: Model
  @Environment(\.dismiss) private var dismiss
  @ViewState private var selection = Set<String>()
  @ViewState private var reviewing = false
  @ViewState private var receipt: MCPSync.Receipt?
  @ViewState private var failure: String?
  @ViewState private var updated = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(receipt != nil ? "MCP sync complete" : reviewing ? "Review changes" : "Sync MCP server")
        .scaledFont(.title2, weight: .bold)
      Text(plan.name).scaledFont(.headline)
      Text(verbatim: "\(plan.source) · \(plan.endpoint)").textSelection(.enabled).lineLimit(3)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if let receipt {
            summary(receipt)
          } else {
            Text(
              "Only the name and HTTPS address are copied. Configure authentication separately in each tool."
            )
            .foregroundStyle(Palette.detail)
            ForEach(plan.destinations) { destination in
              if !reviewing || selection.contains(destination.id) {
                row(destination)
              }
            }
            if reviewing {
              Text(
                "Existing files are backed up before writing. JSON formatting may change. You can undo before closing this window."
              )
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }
      .scrollIndicators(.visible)
      if let failure {
        Text(failure).foregroundStyle(Palette.warningInk).textSelection(.enabled)
      }
      Divider()
      controls.disabled(model.busy)
    }.padding(22).frame(minWidth: 510, idealWidth: 570, minHeight: 420, idealHeight: 570)
      .sheetPanel()
      .interactiveDismissDisabled(model.busy)
      .onDisappear { if updated { refresh() } }
  }

  func row(_ destination: MCPSync.Destination) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        if reviewing {
          Text(destination.readers).scaledFont(.headline)
        } else {
          Toggle(
            destination.readers,
            isOn: Binding(
              get: { selection.contains(destination.id) },
              set: { value in
                if value {
                  selection.insert(destination.id)
                } else {
                  selection.remove(destination.id)
                }
              })
          ).toggleStyle(.checkbox).disabled(!destination.selectable)
        }
        Spacer()
        Text(destination.status.rawValue).scaledFont(.caption)
          .foregroundStyle(destination.status == .different ? Palette.warningInk : Palette.detail)
      }
      Text(destination.id).font(.system(.caption, design: .monospaced))
      Text(destination.detail).textSelection(.enabled)
      if reviewing, let preview = destination.preview {
        Text("Entry to write").scaledFont(.caption)
        Text(verbatim: preview).codePreview()
      }
    }.flowPanel()
  }

  func summary(_ result: MCPSync.Receipt) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("Updated files", systemImage: "checkmark.circle")
      ForEach(result.paths, id: \.self) { Text($0) }
      if !result.backups.isEmpty {
        Text("Local backups").scaledFont(.headline)
        ForEach(result.backups, id: \.self) { Text($0).textSelection(.enabled) }
      }
      Text("Restart the receiving tools if needed. Undo is available until you close this window.")
    }.flowPanel()
  }

  var controls: some View {
    HStack {
      if model.busy { ProgressView().controlSize(.small) }
      if receipt == nil && !reviewing {
        Text("\(selection.count) of \(plan.destinations.count) selected").scaledFont(.caption)
      }
      Spacer()
      if let receipt {
        Button("Undo sync") { undo(receipt) }
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      } else {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        if reviewing {
          Button("Back") { reviewing = false }
          Button("Apply changes") { apply() }.buttonStyle(HarnexitButtonStyle(primary: true))
        } else {
          Button("Review changes…") { reviewing = true }
            .disabled(selection.isEmpty).keyboardShortcut(.defaultAction)
        }
      }
    }
  }

  func apply() {
    let chosen = selection
    let review = plan
    failure = nil
    updated = true
    model.run(
      { try review.apply(chosen) }, label: "Sync MCP server", failed: { failure = $0 },
      done: {
        receipt = $0
      })
  }

  func undo(_ result: MCPSync.Receipt) {
    failure = nil
    model.run(
      { try result.undo() }, label: "Undo MCP sync", failed: { failure = $0 },
      done: { _ in
        model.message = "MCP sync undone."
        dismiss()
      })
  }
}
