import HarnexitKit
import SwiftUI

extension Model {
  func scanHealth() async {
    guard let home, let context, !Task.isCancelled else { return }
    let version = contextVersion
    let rows = installations
    doctorTask?.cancel()
    healthProblem = nil
    healthReport = nil
    let task = Task.detached(priority: .utility) {
      try Task.checkCancellation()
      return try WorkspaceDoctor.scan(home: home, installations: rows, context: context)
    }
    doctorTask = task
    defer { if doctorTask == task { doctorTask = nil } }
    do {
      let report = try await withTaskCancellationHandler {
        try await task.value
      } onCancel: {
        task.cancel()
      }
      guard !task.isCancelled, !Task.isCancelled, version == contextVersion, doctorTask == task
      else { throw CancellationError() }
      dismissedFindings.formIntersection(report.findings)
      healthReport = report
    } catch {
      guard version == contextVersion, doctorTask == task else { return }
      healthProblem = task.isCancelled ? "Scan cancelled" : "Scan failed. Check folder access."
    }
  }

  var healthStatus: String {
    if let healthProblem { return healthProblem }
    guard let report = healthReport else { return "Checking workspace…" }
    return report.findings.isEmpty
      ? "No findings in checked files" : plural(report.findings.count, "finding") + " to review"
  }
  var healthIcon: String {
    if healthProblem != nil { return "exclamationmark.circle" }
    guard let report = healthReport else { return "clock" }
    return report.priority?.icon ?? "checkmark.circle.fill"
  }
  var healthColor: Color {
    if healthProblem != nil { return Palette.warningInk }
    guard let report = healthReport else { return Palette.detail }
    return report.priority?.color ?? Palette.added
  }
}

extension WorkspaceDoctor.Priority {
  var color: Color {
    switch self {
    case .critical: return Palette.destructive
    case .warning: return Palette.warningInk
    case .hint: return Palette.detail
    }
  }
  var icon: String {
    switch self {
    case .critical: return "exclamationmark.octagon.fill"
    case .warning: return "exclamationmark.triangle.fill"
    case .hint: return "info.circle.fill"
    }
  }
}

struct HealthToolbarButton: View {
  @EnvironmentObject var model: Model
  let open: () -> Void
  var body: some View {
    Button(action: open) {
      HStack(spacing: 4) {
        Image(systemName: model.healthIcon).foregroundStyle(model.healthColor)
        if let count = model.healthReport?.findings.count, count > 0 {
          Text(String(count)).monospacedDigit()
        }
      }
    }.accessibilityLabel("Workspace Health").accessibilityValue(model.healthStatus)
      .help("Workspace Health · " + model.healthStatus)
  }
}

struct HealthSummary: View {
  @EnvironmentObject var model: Model
  let open: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("Workspace Health", systemImage: SectionID.doctor.icon).scaledFont(.headline)
        Spacer()
        Button("Scan again") { model.refresh(localOnly: true) }
          .disabled(model.busy || model.doctorTask != nil)
      }
      Button(action: open) {
        HStack {
          VStack(alignment: .leading, spacing: 5) {
            Label(model.healthStatus, systemImage: model.healthIcon).foregroundStyle(
              model.healthColor)
            if let report = model.healthReport {
              Text(
                plural(report.skills, "skill location") + " · " + plural(report.inspected, "file")
                  + " checked"
              )
              .scaledFont(.callout).foregroundStyle(Palette.detail)
              ForEach(
                Array(
                  report.findings.lazy.filter { !model.dismissedFindings.contains($0) }.prefix(3)),
                id: \.self
              ) { item in
                Text(item.category.rawValue + " · " + item.path).lineLimit(1).truncationMode(
                  .middle
                )
                .scaledFont(.callout).foregroundStyle(Palette.detail)
              }
            }
          }
          Spacer()
          Label("View report", systemImage: "chevron.right").foregroundStyle(Palette.accent)
        }.contentShape(Rectangle())
      }.buttonStyle(.plain)
    }.flowPanel()
  }
}
