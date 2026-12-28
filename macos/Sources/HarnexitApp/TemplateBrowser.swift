import HarnexitKit
import SwiftUI

struct TemplateBrowser: View {
  @EnvironmentObject var model: Model
  @Environment(\.dismiss) var dismiss
  let kind: ContextKind
  let home: URL
  var source: ContextItem? = nil
  @ViewState var step = 0
  @ViewState var name = "practices"
  @ViewState var description = ""
  @ViewState var condition = ""
  @ViewState var prompt = ""
  @ViewState var engine = ""
  @ViewState var limited = false
  @ViewState var index = 0
  @ViewState var texts = Templates.practices.map { $0.1 }
  @ViewState var selected: Set<Int> = [0, 1, 2, 3, 5]
  @ViewState var review: FileEditor?
  @ViewState var problem = ""
  var changed: Bool {
    name != "practices" || !description.isEmpty || !condition.isEmpty || !prompt.isEmpty
      || !engine.isEmpty || limited || texts != Templates.practices.map { $0.1 }
      || selected != [0, 1, 2, 3, 5]
  }
  var agent: Bool { kind == .subagents }
  var global: Bool { ContextShare.userScope(home) }
  var targets: [ContextShare.Target] {
    ContextShare.destinations(kind: kind, name: "name", userScope: global).filter { target in
      if let source {
        return source.path.hasPrefix((target.path as NSString).deletingLastPathComponent + "/")
      }
      return !agent || [".claude/", ".cursor/", ".codex/"].contains(where: target.path.hasPrefix)
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(source != nil ? "Duplicate specialist" : agent ? "New subagent" : "Agent templates")
        .scaledFont(.title2, weight: .bold)
      Text((global ? "Global" : "Project") + " · " + home.path).lineLimit(1).truncationMode(.middle)
        .help(home.path).foregroundStyle(Palette.detail)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if let review {
            if agent && source == nil { Text("5 of 5 · Review and save").bold() }
            Text(review.path).bold()
            if let before = review.before {
              Text("Before").bold()
              Text(verbatim: revealingHidden(before)).codePreview()
              Text("The vault will keep the previous version.")
            }
            Text("After").bold()
            Text(verbatim: revealingHidden(review.text)).codePreview()
          } else if source != nil {
            TextField("Unique name", text: $name)
            Text("Keep the original configuration and permissions.")
          } else if agent {
            wizard
          } else {
            destination
            if kind != .instructions { TextField("File name", text: $name) }
            Text(
              "Written guidance only. Harnesses may interpret these instructions differently. Commands are never run here."
            ).foregroundStyle(Palette.detail)
            ForEach(texts.indices, id: \.self) { i in
              Toggle(
                Templates.practices[i].0,
                isOn: Binding(
                  get: { selected.contains(i) },
                  set: { if $0 { selected.insert(i) } else { selected.remove(i) } })
              ).bold()
              if selected.contains(i) {
                TextField("Guidance", text: $texts[i], axis: .vertical).textFieldStyle(
                  .roundedBorder)
              } else {
                Text(Templates.practices[i].1).lineLimit(2).foregroundStyle(Palette.detail)
              }
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
      }
      if !problem.isEmpty { Text(problem).foregroundStyle(Palette.warningInk) }
      HStack {
        Button("Cancel") { if model.allowDiscard() { dismiss() } }
        Spacer()
        if review != nil || step > 0 {
          Button("Back") {
            problem = ""
            if review != nil { review = nil } else { step -= 1 }
          }
        }
        if let review {
          Button("Save") { save(review) }.buttonStyle(HarnexitButtonStyle(primary: true))
        } else if agent && source == nil && step == 0 {
          EmptyView()
        } else if agent && source == nil && step < 3 {
          Button("Continue") { step += 1 }
        } else {
          Button("Preview changes") {
            do {
              try preview()
              problem = ""
            } catch { problem = error.localizedDescription }
          }
        }
      }
    }.padding(22).frame(width: 610, height: 530).background(Palette.workspace).foregroundStyle(
      Palette.ink
    ).tint(Palette.accent).disabled(model.busy).interactiveDismissDisabled(model.busy || changed)
      .onChange(of: changed, initial: true) { _, value in model.dirtyEditor = value }
      .onDisappear { model.dirtyEditor = false }
  }
  var destination: some View {
    Picker("Destination", selection: $index) {
      ForEach(targets.indices, id: \.self) { i in
        Text(kind == .instructions ? targets[i].path : targets[i].title).tag(i)
      }
    }.workspacePicker()
  }
  @ViewBuilder var wizard: some View {
    switch step {
    case 0:
      Text("1 of 5 · Choose a specialist").bold()
      Button("Start blank") { choose("", "") }
      ForEach(Templates.agents.indices, id: \.self) { i in
        let entry = Templates.agents[i]
        Button {
          choose(entry.0, entry.1)
        } label: {
          VStack(alignment: .leading) {
            Text(entry.0).bold()
            Text(entry.1).foregroundStyle(Palette.detail)
          }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
        }
      }
    case 1:
      Text("2 of 5 · Define the purpose").bold()
      TextField("Name in lowercase with hyphens", text: $name)
      TextField("Description", text: $description)
      TextField("When to delegate", text: $condition)
      Text("Instructions")
      TextEditor(text: $prompt).frame(height: 170)
    case 2:
      Text("3 of 5 · Harness and model").bold()
      destination
      TextField("Model ID (inherit by default)", text: $engine)
    default:
      Text("4 of 5 · Tools and permissions").bold()
      Toggle("Request read-only access", isOn: $limited)
      Text(
        !limited
          ? "Use the parent harness defaults."
          : targets[index].path.hasPrefix(".claude/")
            ? "Native Claude Code allowlist for Read, Grep and Glob."
            : "Written guidance only. Parent permissions still apply.")
    }
  }
  func choose(_ title: String, _ detail: String) {
    name = title.lowercased().replacingOccurrences(of: " ", with: "-")
    description = detail
    prompt =
      detail.isEmpty
      ? ""
      : detail
        + ". Report findings with file references, impact and concrete recommendations. Identify any checks you could not perform."
    step = 1
  }
  static func duplicatePath(_ source: String, name: String) -> String {
    let directory = (source as NSString).deletingLastPathComponent
    return directory + "/" + name + "." + (source as NSString).pathExtension
  }
  func preview() throws {
    guard targets.indices.contains(index),
      kind == .instructions
        || name.range(of: "^[a-z][a-z0-9-]{0,63}$", options: .regularExpression) != nil
    else {
      throw HubError(
        "Choose a supported destination and a lowercase name with letters, digits or hyphens.")
    }
    let target = targets[index]
    let path: String
    if let source {
      path = Self.duplicatePath(source.path, name: name)
    } else {
      path = target.path.replacingOccurrences(of: "/name.", with: "/" + name + ".")
    }
    let before = try ContextShare.read(home: home, path: path)
    let output: String
    if agent {
      guard before == nil else { throw HubError("A specialist with this name already exists.") }
      for item in model.context?.items ?? []
      where item.kind == .subagents && !item.linked
        && (item.path as NSString).deletingLastPathComponent
          == (path as NSString).deletingLastPathComponent
      {
        if let raw = try ContextShare.read(home: home, path: item.path),
          let info = try? Templates.inspect(raw, path: item.path),
          info.fields["name"]?.lowercased() == name
        {
          throw HubError("The name is already used by " + item.path)
        }
      }
      if let source {
        guard let raw = try ContextShare.read(home: home, path: source.path) else {
          throw HubError("The source file is missing.")
        }
        output = try Templates.duplicate(raw, path: source.path, name: name)
      } else {
        guard !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
          throw HubError("Enter a description.")
        }
        output = try Templates.specialist(
          name: name,
          description: description + (condition.isEmpty ? "" : ". Delegate when " + condition),
          prompt: prompt, model: engine, limited: limited, target: target)
      }
    } else {
      output = try Templates.append(
        selected.sorted().map { (Templates.practices[$0].0, texts[$0]) }, to: before, target: target
      )
    }
    try ContextShare.validate(path: path, text: output)
    review = FileEditor(path: path, before: before, text: output)
  }
  func save(_ file: FileEditor) {
    guard home == model.home else {
      problem = "Workspace changed. Reopen the preview."
      return
    }
    let root = home
    model.run(
      { try ContextShare.save(home: root, path: file.path, before: file.before, text: file.text) },
      failed: { problem = $0 },
      done: { _ in
        dismiss()
        model.message = "Saved " + file.path
        model.refresh()
      })
  }
}
