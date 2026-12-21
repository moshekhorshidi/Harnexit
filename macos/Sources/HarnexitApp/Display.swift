import AppKit
import SwiftUI

/// UserDefaults keys for the display options in Settings.
enum DisplayKey {
  static let textScale = "display.textScale"
  static let boldText = "display.boldText"
  static let appearance = "display.appearance"
  static let controlSize = "display.controlSize"
  static let density = "display.density"
  static let monospacedPaths = "display.monospacedPaths"
  static let dateStyle = "display.dateStyle"
  static let editorWide = "editor.wide"
  static let editorFontSize = "display.editorFontSize"
  static let editorMonospaced = "display.editorMonospaced"
  static let all = [
    textScale, boldText, appearance, controlSize, density, monospacedPaths, dateStyle,
    editorFontSize, editorMonospaced, editorWide,
  ]
}

enum TextScale {
  static let range = 0.8...1.8
  static let step = 0.1
  static func clamped(_ value: Double) -> Double {
    min(max((value * 10).rounded() / 10, range.lowerBound), range.upperBound)
  }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
  case system, light, dark
  var id: Self { self }
  var title: String {
    switch self {
    case .system: return "Match System"
    case .light: return "Light"
    case .dark: return "Dark"
    }
  }
  var appearance: NSAppearance? {
    switch self {
    case .system: return nil
    case .light: return NSAppearance(named: .aqua)
    case .dark: return NSAppearance(named: .darkAqua)
    }
  }
}

enum ControlSizeOption: String, CaseIterable, Identifiable {
  case small, regular, large
  var id: Self { self }
  var title: String { rawValue.capitalized }
  var controlSize: ControlSize {
    switch self {
    case .small: return .small
    case .regular: return .regular
    case .large: return .large
    }
  }
}

enum Density: String, CaseIterable, Identifiable {
  case compact, standard, comfortable
  var id: Self { self }
  var title: String { rawValue.capitalized }
  var rowPadding: CGFloat {
    switch self {
    case .compact: return 2
    case .standard: return 6
    case .comfortable: return 12
    }
  }
}

enum DateStyleOption: String, CaseIterable, Identifiable {
  case absolute, relative
  var id: Self { self }
  var title: String { self == .absolute ? "Date and time" : "Relative (2 days ago)" }
  func format(_ date: Date) -> String {
    switch self {
    case .absolute: return date.formatted(date: .abbreviated, time: .shortened)
    case .relative: return date.formatted(.relative(presentation: .named))
    }
  }
}

/// Display options resolved from Settings and passed down the view hierarchy.
struct DisplaySettings {
  var textScale = 1.0
  var boldText = false
  var controlSize = ControlSizeOption.regular
  var density = Density.standard
  var monospacedPaths = true
  var dateStyle = DateStyleOption.absolute
  var editorFontSize = 13.0
  var editorMonospaced = true

  /// Dialogs grow with large text so their contents keep fitting.
  var sheetScale: CGFloat { CGFloat(max(1, min(textScale, 1.6))) }
  /// The chosen control size, raised to Large for large text so menu and
  /// picker bezels fit their labels.
  var effectiveControlSize: ControlSize {
    textScale >= 1.3 && controlSize != .large ? .large : controlSize.controlSize
  }

  func font(_ style: Font.TextStyle, weight: Font.Weight? = nil, design: Font.Design = .default)
    -> Font
  {
    var resolved = weight ?? (style == .headline ? .bold : .regular)
    if boldText {
      resolved = resolved == .regular ? .semibold : resolved == .semibold ? .bold : .heavy
    }
    return .system(
      size: (style.macPointSize * textScale).rounded(), weight: resolved, design: design)
  }
  var pathFont: Font { font(.caption, design: monospacedPaths ? .monospaced : .default) }
  var editorFont: Font {
    .system(
      size: editorFontSize, weight: boldText ? .semibold : .regular,
      design: editorMonospaced ? .monospaced : .default)
  }
}

extension Font.TextStyle {
  /// Default macOS point sizes, scaled by the Text size setting.
  var macPointSize: CGFloat {
    switch self {
    case .largeTitle: return 26
    case .title: return 22
    case .title2: return 17
    case .title3: return 15
    case .callout: return 12
    case .subheadline: return 11
    case .footnote, .caption, .caption2: return 10
    default: return 13
    }
  }
}

private struct DisplaySettingsKey: EnvironmentKey {
  static let defaultValue = DisplaySettings()
}

extension EnvironmentValues {
  var display: DisplaySettings {
    get { self[DisplaySettingsKey.self] }
    set { self[DisplaySettingsKey.self] = newValue }
  }
}

private struct ScaledFont: ViewModifier {
  @Environment(\.display) private var display
  let style: Font.TextStyle
  let weight: Font.Weight?
  let design: Font.Design
  func body(content: Content) -> some View {
    content.font(display.font(style, weight: weight, design: design))
  }
}

/// Reads the stored options and applies them to a window's contents.
private struct DisplayRoot: ViewModifier {
  @AppStorage(DisplayKey.textScale) private var textScale = 1.0
  @AppStorage(DisplayKey.boldText) private var boldText = false
  @AppStorage(DisplayKey.appearance) private var appearance = AppearanceMode.system
  @AppStorage(DisplayKey.controlSize) private var controlSize = ControlSizeOption.regular
  @AppStorage(DisplayKey.density) private var density = Density.standard
  @AppStorage(DisplayKey.monospacedPaths) private var monospacedPaths = true
  @AppStorage(DisplayKey.dateStyle) private var dateStyle = DateStyleOption.absolute
  @AppStorage(DisplayKey.editorFontSize) private var editorFontSize = 13.0
  @AppStorage(DisplayKey.editorMonospaced) private var editorMonospaced = true

  func body(content: Content) -> some View {
    let display = DisplaySettings(
      textScale: TextScale.clamped(textScale), boldText: boldText, controlSize: controlSize,
      density: density, monospacedPaths: monospacedPaths, dateStyle: dateStyle,
      editorFontSize: editorFontSize, editorMonospaced: editorMonospaced)
    content
      .environment(\.display, display)
      .font(display.font(.body))
      .onAppear { NSApp?.appearance = appearance.appearance }
      .onChange(of: appearance) { _, mode in NSApp?.appearance = mode.appearance }
  }
}

private struct ScaledControls: ViewModifier {
  @Environment(\.display) private var display
  func body(content: Content) -> some View {
    content.disclosureGroupStyle(WorkspaceDisclosureStyle()).menuStyle(.button).menuIndicator(
      .hidden
    ).buttonStyle(HarnexitButtonStyle()).controlSize(display.effectiveControlSize)
  }
}

extension View {
  func scaledFont(
    _ style: Font.TextStyle, weight: Font.Weight? = nil, design: Font.Design = .default
  ) -> some View {
    modifier(ScaledFont(style: style, weight: weight, design: design))
  }
  /// Applies the stored display settings. Use once per window.
  func displaySettings() -> some View { modifier(DisplayRoot()) }
  /// Sizes buttons and controls for the chosen text size. Toolbars keep their system style.
  func scaledControls() -> some View { modifier(ScaledControls()) }
}
