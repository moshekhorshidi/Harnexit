import AppKit
import SwiftUI

enum Palette {
  // Resolve against the window appearance, including changes to Match System.
  private static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(
      nsColor: NSColor(name: nil) { appearance in
        let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        return NSColor(
          srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
          blue: CGFloat(rgb & 255) / 255, alpha: 1)
      })
  }

  private static let teal: UInt32 = 0x0D363B
  private static let mint: UInt32 = 0x8CE6C6
  static let workspace = adaptive(0xFDFDFD, teal)
  static let sidebar = adaptive(0xE4EFEB, 0x103E42)
  static let surface = adaptive(0xEDF4F3, 0x134549)
  static let panel = adaptive(0xFFFFFF, 0x134549)
  static let ink = adaptive(teal, 0xF1FBF8)
  static let detail = adaptive(0x476461, 0xBCD6D2)
  static let accent = adaptive(teal, mint)
  static let onSelection = adaptive(teal, teal)
  static let change = adaptive(0xD9FAEE, 0x1B5B53)
  static let warning = adaptive(0xFDEDCF, 0x59431F)
  static let warningInk = adaptive(0x603D09, 0xFFE5AF)
  static let border = ink.opacity(0.16)
  static let control = adaptive(0xE1EEEB, 0x20585C)
  static let destructive = adaptive(0xA52929, 0xFFB8AF)
  /// Added lines in a diff.
  static let added = adaptive(0x1F6B3A, 0x8CE6A6)
  static let syntaxKey = adaptive(0x3448A1, 0xB8D8FF)
  static let syntaxLiteral = adaptive(0x81356C, 0xFFC6E7)
  /// Laid over the system sidebar material, so the sidebar keeps its
  /// translucency and selection but takes the app's mint or teal.
  static let sidebarTint = adaptive(0xCFEBE1, 0x0D363B).opacity(0.6)
}

struct HarnexitButtonStyle: ButtonStyle {
  @Environment(\.display) private var display
  @Environment(\.isEnabled) private var enabled
  @Environment(\.isFocused) private var focused
  var primary = false
  /// A small button for secondary actions such as links to documentation.
  var compact = false

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: compact ? 6 : 7)
    let padding: CGFloat =
      if compact {
        3
      } else {
        switch display.effectiveControlSize {
        case .small: 4
        case .large: 9
        default: 6
        }
      }
    let foreground = configuration.role == .destructive ? Palette.destructive : Palette.ink
    let fill = primary ? Palette.onSelection : Palette.control
    configuration.label
      .font(display.font(compact ? .caption : .body, weight: .semibold))
      .foregroundStyle(enabled ? (primary ? Color.white : foreground) : Palette.detail)
      .padding(.horizontal, padding + 5).padding(.vertical, padding)
      // A button's title is part of the control, not text to select.
      .textSelection(.disabled)
      .background(enabled ? fill : Color.clear, in: shape)
      .overlay(
        shape.strokeBorder(
          enabled && primary ? Palette.accent : Palette.border,
          style: StrokeStyle(lineWidth: 1, dash: enabled ? [] : [4, 3]))
      )
      .overlay(shape.inset(by: -2).stroke(Palette.accent, lineWidth: focused ? 2 : 0))
      .contentShape(shape)
      .opacity(configuration.isPressed ? 0.75 : 1)
  }
}

// Keep actions together when there is room, including at larger text sizes.
struct ActionRow<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack { content }.fixedSize()
      VStack(alignment: .leading) { content }
    }
  }
}

private struct WorkspaceField: ViewModifier {
  @FocusState private var focused: Bool
  @Environment(\.isEnabled) private var enabled

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 7)
    content.textFieldStyle(.plain).focused($focused)
      .padding(.horizontal, 9).padding(.vertical, 6)
      .background(Palette.panel, in: shape)
      .overlay(
        shape.strokeBorder(
          focused ? Palette.accent : Palette.border,
          lineWidth: focused ? 2 : 1
        ).allowsHitTesting(false)
      )
      .opacity(enabled ? 1 : 0.6)
  }
}

extension View {
  func workspaceField() -> some View { modifier(WorkspaceField()) }

  func workspaceSurface() -> some View {
    frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(Palette.workspace.ignoresSafeArea())
      .foregroundStyle(Palette.ink).tint(Palette.accent)
  }

  func workspaceForm() -> some View {
    formStyle(.grouped).scrollContentBackground(.hidden).workspaceSurface()
  }

  func groupedRow() -> some View {
    padding(.horizontal, 10).padding(.vertical, 3)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
      .listRowSeparator(.hidden)
  }

  func codePreview() -> some View {
    scaledFont(.body, design: .monospaced).textSelection(.enabled)
      .fixedSize(horizontal: false, vertical: true)
      .padding(12).frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.surface, in: RoundedRectangle(cornerRadius: 8))
  }

  func sheetPanel() -> some View {
    let shape = RoundedRectangle(cornerRadius: 16)
    return scaledControls().foregroundStyle(Palette.ink).tint(Palette.accent)
      .background(shape.fill(Palette.panel).shadow(color: .black.opacity(0.10), radius: 7, y: 3))
      .overlay(shape.strokeBorder(Palette.border))
      .padding(10).background(Palette.workspace)
  }
}

private struct WorkspacePicker: ViewModifier {
  func body(content: Content) -> some View {
    content.pickerStyle(.menu).buttonStyle(.bordered).menuIndicator(.visible).tint(Palette.accent)
  }
}
extension View {
  func workspacePicker() -> some View { modifier(WorkspacePicker()) }

  func dropdownLabel() -> some View {
    HStack(spacing: 7) {
      self
      Image(systemName: "chevron.down").scaledFont(.caption, weight: .bold).accessibilityHidden(
        true)
    }
  }
}

struct WorkspaceDisclosureStyle: DisclosureGroupStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Button {
        configuration.isExpanded.toggle()
      } label: {
        HStack(spacing: 10) {
          Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
            .scaledFont(.body, weight: .bold).frame(width: 18).accessibilityHidden(true)
          configuration.label
          Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, minHeight: 24, alignment: .leading).contentShape(Rectangle())
      }.buttonStyle(HarnexitButtonStyle())
        .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")
      if configuration.isExpanded { configuration.content }
    }
  }
}

/// One selection surface per content row. The navigation sidebar retains native List selection.
struct WorkspaceChoice<Content: View>: View {
  let selected: Bool
  let icon: String
  let action: () -> Void
  @ViewBuilder let content: () -> Content
  var body: some View {
    Button(action: action) {
      HStack(alignment: .top, spacing: 8) {
        Image(systemName: selected ? "checkmark.circle.fill" : icon).frame(width: 18)
          .accessibilityHidden(true)
        content()
      }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Palette.ink)
        .background(selected ? Palette.change : Color.clear, in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
    }.buttonStyle(.plain).textSelection(.disabled).accessibilityAddTraits(
      selected ? .isSelected : [])
  }
}

struct WorkspaceChoices<ID: Hashable, Content: View>: View {
  let ids: [ID]
  @Binding var selection: ID?
  @ViewBuilder let content: () -> Content
  @FocusState private var focused: Bool

  static func next(_ ids: [ID], from selection: ID?, offset: Int) -> ID? {
    guard !ids.isEmpty else { return nil }
    guard let selection, let index = ids.firstIndex(of: selection) else {
      return offset > 0 ? ids.first : ids.last
    }
    return ids[min(ids.count - 1, max(0, index + offset))]
  }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 6) { content() }
      }.textSelection(.disabled)
        .focusable().focused($focused).focusEffectDisabled()
        .onAppear { if let selection { proxy.scrollTo(selection) } }
        .simultaneousGesture(TapGesture().onEnded { focused = true })
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
          guard let next = Self.next(ids, from: selection, offset: press.key == .upArrow ? -1 : 1)
          else { return .ignored }
          selection = next
          proxy.scrollTo(next)
          return .handled
        }
    }
  }
}
