import AppKit
import HarnexitKit
import SwiftUI

struct EditorPanel<Content: View>: View {
  @EnvironmentObject private var model: Model
  @Environment(\.display) private var display
  @ViewState private var confirming = false
  let title: String
  let subtitle: String
  let note: String
  let action: String
  let dirty: Bool
  var valid = true
  let cancel: () -> Void
  let save: () -> Void
  @ViewBuilder let content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          Text(title).scaledFont(.title2, weight: .bold).lineLimit(1).help(title)
          Text(subtitle).font(display.pathFont).foregroundStyle(Palette.detail)
            .lineLimit(2).truncationMode(.middle).help(subtitle)
        }
        Spacer()

      }
      content().frame(maxWidth: .infinity, maxHeight: .infinity)
      if let problem = model.fileProblem {
        ScrollView {
          Label(problem, systemImage: "exclamationmark.triangle").scaledFont(.callout)
            .foregroundStyle(Palette.warningInk).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxHeight: 72).padding(8)
          .background(Palette.warning, in: RoundedRectangle(cornerRadius: 8))
      }
      HStack {
        Text(note).scaledFont(.caption).foregroundStyle(Palette.detail)
        Spacer()
        if model.busy { ProgressView().controlSize(.small) }
        Button("Cancel") {
          if dirty { confirming = true } else { cancel() }
        }.keyboardShortcut(.cancelAction)
        Button(action: save) { Text(action).scaledFont(.body) }
          .buttonStyle(HarnexitButtonStyle(primary: true)).keyboardShortcut("s")
          .disabled(!dirty || !valid)
      }
    }
    .padding(20).workspaceSheet(editor: true).disabled(model.busy)
    .onChange(of: dirty, initial: true) { _, value in model.dirtyEditor = value }
    .onDisappear { model.dirtyEditor = false }
    .interactiveDismissDisabled(dirty || model.busy)
    .alert("Discard unsaved changes?", isPresented: $confirming) {
      Button("Keep editing", role: .cancel) {}
      Button("Discard changes", role: .destructive, action: cancel)
    }
  }
}

struct DocumentEditor: View {
  @Environment(\.display) private var display
  @ViewState private var text: String
  let title: String
  let subtitle: String
  let note: String
  let action: String
  let original: String
  let cancel: () -> Void
  let save: (String) -> Void

  init(
    title: String, subtitle: String, note: String, action: String, original: String,
    cancel: @escaping () -> Void, save: @escaping (String) -> Void
  ) {
    self.title = title
    self.subtitle = subtitle
    self.note = note
    self.action = action
    self.original = original
    self.cancel = cancel
    self.save = save
    _text = ViewState(initialValue: original)
  }

  var body: some View {
    EditorPanel(
      title: title, subtitle: subtitle, note: note, action: action,
      dirty: !text.utf8.elementsEqual(original.utf8), cancel: cancel,
      save: { save(text) },
      content: {
        CodeEditor(text: $text, original: original, title: title).padding(8)
          .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
      })
  }
}

enum PanelSize: String, CaseIterable {
  case narrow = "Narrow"
  case medium = "Medium"
  case large = "Large"
  func fitted(scale: CGFloat, screen: CGSize) -> CGSize {
    CGSize(
      width: min(dimensions.width * scale, screen.width - 48),
      height: min(dimensions.height * scale, screen.height - 100))
  }
  var dimensions: CGSize {
    switch self {
    case .narrow: CGSize(width: 620, height: 480)
    case .medium: CGSize(width: 850, height: 620)
    case .large: CGSize(width: 1100, height: 760)
    }
  }
}
struct PanelOverride: EnvironmentKey { static let defaultValue: PanelSize? = nil }
extension EnvironmentValues {
  var panelOverride: PanelSize? {
    get { self[PanelOverride.self] }
    set { self[PanelOverride.self] = newValue }
  }
}
struct PanelModifier: ViewModifier {
  @AppStorage("defaultWindowSize") var preference = PanelSize.medium
  @ViewState var temporary: PanelSize?
  @Environment(\.display) var display
  var editor: Bool
  @Environment(\.panelOverride) var overrideSize
  var initial: PanelSize {
    if let overrideSize { return overrideSize }
    if editor, UserDefaults.standard.object(forKey: "defaultWindowSize") == nil,
      let wide = UserDefaults.standard.object(forKey: DisplayKey.editorWide) as? Bool
    {
      return wide ? .large : .narrow
    }
    return preference
  }
  func body(content: Content) -> some View {
    let screen =
      (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame.size
      ?? CGSize(width: 1120, height: 780)
    let size = (temporary ?? initial).fitted(scale: display.sheetScale, screen: screen)
    VStack(spacing: 0) {
      Picker(
        "Window size", selection: Binding(get: { temporary ?? initial }, set: { temporary = $0 })
      ) {
        ForEach(PanelSize.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.workspacePicker().labelsHidden().fixedSize().frame(
        maxWidth: .infinity, alignment: .trailing
      ).padding(
        [.top, .horizontal], 12)
      content.frame(maxWidth: .infinity, maxHeight: .infinity)
    }.frame(
      width: size.width,
      height: size.height
    ).sheetPanel()
  }
}
extension View {
  func workspaceSheet(editor: Bool = false) -> some View { modifier(PanelModifier(editor: editor)) }
}
struct DocumentDisclosure: View {
  let text: String?
  @ViewState var expanded = true
  var body: some View {
    if let text { DisclosureGroup("SKILL.md", isExpanded: $expanded) { Text(text).codePreview() } }
  }
}
struct RevisionDocument: View {
  @EnvironmentObject var model: Model
  let asset: Asset
  let digest: String
  @ViewState var document = ""
  var body: some View {
    Text(verbatim: document.isEmpty ? "Loading revision…" : revealingHidden(document)).codePreview()
      .task(id: digest) {
        document = ""
        guard let home = model.home else { return }
        let item = asset
        let version = digest
        let value = await Task.detached {
          try? Library(home: home).previewDocument(item, digest: version)
        }.value
        if !Task.isCancelled { document = value ?? "Revision unavailable" }
      }
  }
}
