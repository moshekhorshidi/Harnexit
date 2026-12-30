import SwiftUI

/// Harnexit ▸ Settings… (⌘,). Every change applies immediately.
struct SettingsView: View {
  @Environment(\.display) private var display
  var body: some View {
    TabView {
      GeneralSettings()
        .tabItem { Label("General", systemImage: "gearshape") }
      AppearanceSettings()
        .tabItem { Label("Appearance", systemImage: "textformat.size") }
      SidebarSettings()
        .tabItem { Label("Sidebar", systemImage: "sidebar.left") }
      UpdateSettings()
        .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
    }
    .frame(width: 540 * display.sheetScale, height: 620 * display.sheetScale)
  }
}

struct GeneralSettings: View {
  @EnvironmentObject var model: Model
  @AppStorage(Model.resumeKey) var resume = false
  var body: some View {
    Form {
      Section {
        Toggle("Reopen the last workspace at launch", isOn: $resume).onChange(of: resume) {
          _, enabled in
          if enabled, let home = model.home, model.demo != home {
            UserDefaults.standard.set(home.path, forKey: Model.lastKey)
          } else {
            UserDefaults.standard.removeObject(forKey: Model.lastKey)
          }
        }
        Text(
          "Remembers the folder path on this Mac. Git Sync stays off until you approve it again."
        ).scaledFont(.caption)
      }
    }.workspaceForm().scaledControls()
  }
}

struct UpdateSettings: View {
  @AppStorage(AppInfo.automaticUpdatesKey) private var automaticUpdates = true
  var body: some View {
    Form {
      Section {
        Toggle("Check for critical updates when Harnexit opens", isOn: $automaticUpdates)
        Text(
          "Only critical fixes trigger a notice at launch. You can keep using Harnexit without upgrading. Choose Harnexit ▸ Check for Updates… to see optional releases on GitHub."
        ).scaledFont(.caption).foregroundStyle(Palette.detail)
      }
      Section {
        LabeledContent("Installed version", value: AppInfo.version)
        if let build = AppInfo.build {
          // Increases with every build, so a bug report can name the exact one.
          LabeledContent("Build", value: build)
        }
        UpdateStatusView()
      }
    }.workspaceForm().scaledControls()
  }
}

struct AppearanceSettings: View {
  @Environment(\.display) private var display
  @AppStorage(DisplayKey.textScale) private var textScale = 1.0
  @AppStorage(DisplayKey.boldText) private var boldText = false
  @AppStorage(DisplayKey.appearance) private var appearance = AppearanceMode.system
  @AppStorage("defaultWindowSize") private var windowSize = PanelSize.medium
  @AppStorage(DisplayKey.controlSize) private var controlSize = ControlSizeOption.regular
  @AppStorage(DisplayKey.density) private var density = Density.standard
  @AppStorage(DisplayKey.monospacedPaths) private var monospacedPaths = true
  @AppStorage(DisplayKey.dateStyle) private var dateStyle = DateStyleOption.absolute
  @AppStorage(DisplayKey.editorFontSize) private var editorFontSize = 13.0
  @AppStorage(DisplayKey.editorMonospaced) private var editorMonospaced = true

  var body: some View {
    Form {
      Section("Text") {
        LabeledContent("Text size") {
          HStack {
            Button {
              textScale = TextScale.clamped(textScale - TextScale.step)
            } label: {
              Image(systemName: "textformat.size.smaller")
            }.accessibilityLabel("Make text smaller").help("Make text smaller (⌘−)")
            Slider(value: $textScale, in: TextScale.range, step: TextScale.step)
              .frame(minWidth: 160)
            Button {
              textScale = TextScale.clamped(textScale + TextScale.step)
            } label: {
              Image(systemName: "textformat.size.larger")
            }.accessibilityLabel("Make text bigger").help("Make text bigger (⌘=)")
            Text("\(Int((TextScale.clamped(textScale) * 100).rounded()))%")
              .monospacedDigit().frame(minWidth: 44, alignment: .trailing)
          }
        }
        Toggle("Bold text", isOn: $boldText)
        Text("Use View ▸ Make Text Bigger (⌘=), Make Text Smaller (⌘−) and Actual Size (⌘0).")
          .scaledFont(.caption).foregroundStyle(Palette.detail)
      }
      Section("Layout") {
        Picker("Default window size", selection: $windowSize) {
          ForEach(PanelSize.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.workspacePicker()
        Picker("Appearance", selection: $appearance) {
          ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
        }.workspacePicker()
        Picker("Buttons and controls", selection: $controlSize) {
          ForEach(ControlSizeOption.allCases) { Text($0.title).tag($0) }
        }.workspacePicker()
        Picker("Row spacing", selection: $density) {
          ForEach(Density.allCases) { Text($0.title).tag($0) }
        }.workspacePicker()
      }
      Section("Format") {
        Toggle("Show folder paths in a monospaced font", isOn: $monospacedPaths)
        Picker("Dates", selection: $dateStyle) {
          ForEach(DateStyleOption.allCases) { Text($0.title).tag($0) }
        }.workspacePicker()
      }
      Section("Text editor") {
        Stepper(value: $editorFontSize, in: 10...28, step: 1) {
          Text("Editor font size: \(Int(editorFontSize)) pt")
        }
        Toggle("Monospaced editor font", isOn: $editorMonospaced)
      }
      Section("Preview") {
        VStack(alignment: .leading, spacing: 4) {
          Text("review").scaledFont(.headline)
          Text(".claude/skills/review").font(display.pathFont).foregroundStyle(Palette.detail)
          Text("Saved " + dateStyle.format(Date().addingTimeInterval(-172_800)))
            .scaledFont(.caption).foregroundStyle(Palette.detail)
          Text("---\nname: review\ndescription: Review changes\n---").font(display.editorFont)
            .textSelection(.enabled).padding(8)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
        }.padding(.vertical, density.rowPadding)
      }
      HStack {
        Spacer()
        Button("Restore defaults") {
          for key in DisplayKey.all { UserDefaults.standard.removeObject(forKey: key) }
        }
      }
    }
    .workspaceForm()
    .scaledControls()
  }
}

/// View menu commands for text size.
struct TextSizeCommands: Commands {
  @AppStorage(DisplayKey.textScale) private var textScale = 1.0
  var body: some Commands {
    CommandGroup(after: .toolbar) {
      Divider()
      Button("Make Text Bigger") { textScale = TextScale.clamped(textScale + TextScale.step) }
        .keyboardShortcut("=")
        .disabled(textScale >= TextScale.range.upperBound)
      Button("Make Text Smaller") { textScale = TextScale.clamped(textScale - TextScale.step) }
        .keyboardShortcut("-")
        .disabled(textScale <= TextScale.range.lowerBound)
      Button("Actual Size") { textScale = 1 }.keyboardShortcut("0")
      Divider()
    }
  }
}
