import HarnexitKit
import SwiftUI

enum SidebarGroup: String, CaseIterable {
  case workspace, context, about
  var title: String {
    switch self {
    case .workspace: return "Workspace"
    case .context: return "Context"
    case .about: return "About"
    }
  }
}

/// One line of the sidebar order: a group title or a tab.
enum SidebarEntry: Hashable, Identifiable {
  case group(SidebarGroup)
  case tab(SectionID)
  var id: String { key }
  var key: String {
    switch self {
    case .group(let group): return "group." + group.rawValue
    case .tab(let section): return section.key
    }
  }
}

extension SectionID {
  var sidebarTitle: String {
    switch self {
    case .doctor: return "Health"
    case .repo: return "Git Sync"
    default: return title
    }
  }

  /// A stable name for Settings, independent of the title shown.
  var key: String {
    switch self {
    case .doctor: return "doctor"
    case .search: return "search"
    case .home: return "home"
    case .harnesses: return "harnesses"
    case .library: return "library"
    case .projects: return "projects"
    case .mcp: return "mcp"
    case .repo: return "repo"
    case .trash: return "trash"
    case .team: return "team"
    case .context(let kind): return "context." + kind.rawValue
    case .link(let link): return "link." + link.rawValue
    }
  }
}

struct SidebarSection: Identifiable {
  let group: SidebarGroup?
  var tabs: [SectionID]
  var id: String { group?.rawValue ?? "top" }
}

/// The user's sidebar order and hidden tabs, stored as comma-separated keys.
struct SidebarLayout: Equatable {
  static let orderKey = "sidebar.order"
  static let hiddenKey = "sidebar.hidden"
  static let collapsedKey = "sidebar.collapsed"
  static let standard: [SidebarEntry] =
    [.tab(.home), .tab(.doctor), .group(.workspace)]
    + SectionID.workspace.filter { $0 != .doctor }.map(SidebarEntry.tab)
    + [.group(.context)] + ContextKind.allCases.map { .tab(.context($0)) }
    + [.group(.about)] + SectionID.about.map(SidebarEntry.tab)

  var entries: [SidebarEntry]
  var hidden: Set<String>

  init(order: String = "", hidden: String = "") {
    let known = Dictionary(uniqueKeysWithValues: Self.standard.map { ($0.key, $0) })
    var seen = Set<String>()
    var list = order.split(separator: ",").compactMap { known[String($0)] }
      .filter { seen.insert($0.key).inserted }
    // A tab missing from the saved order, such as one added in a later
    // version, goes after the entry it follows by default.
    for (index, entry) in Self.standard.enumerated() where !seen.contains(entry.key) {
      let previous = Self.standard[..<index].last { seen.contains($0.key) }
      let position = previous.flatMap { list.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
      list.insert(entry, at: position)
      seen.insert(entry.key)
    }
    entries = list
    self.hidden = Set(hidden.split(separator: ",").map(String.init)).subtracting(["home"])
  }

  var order: String { entries == Self.standard ? "" : entries.map(\.key).joined(separator: ",") }
  var hiddenText: String { hidden.sorted().joined(separator: ",") }

  /// Visible tabs in order. Tabs above the first group title have no group.
  var sections: [SidebarSection] {
    var result = [SidebarSection(group: nil, tabs: [])]
    for entry in entries {
      switch entry {
      case .group(let group): result.append(SidebarSection(group: group, tabs: []))
      case .tab(let tab):
        if !hidden.contains(tab.key) { result[result.count - 1].tabs.append(tab) }
      }
    }
    return result.filter { !$0.tabs.isEmpty }
  }

  mutating func move(_ index: Int, by offset: Int) {
    let target = index + offset
    guard entries.indices.contains(index), entries.indices.contains(target) else { return }
    entries.swapAt(index, target)
  }
}

struct WorkspaceSidebar: View {
  @EnvironmentObject var model: Model
  @Environment(\.display) var display
  @Binding var section: SectionID?
  @AppStorage(SidebarLayout.orderKey) var order = ""
  @AppStorage(SidebarLayout.hiddenKey) var hidden = ""
  @AppStorage(SidebarLayout.collapsedKey) var collapsed = ""

  var body: some View {
    List(selection: $section) {
      ForEach(SidebarLayout(order: order, hidden: hidden).sections) { block in
        if let group = block.group {
          Section(group.title, isExpanded: expanded(group)) {
            ForEach(block.tabs, id: \.self) { row($0) }
          }
        } else {
          ForEach(block.tabs, id: \.self) { row($0) }
        }
      }
    }
    .listStyle(.sidebar)
    // Keep the system material and selection, tinted with the app's colours.
    .scrollContentBackground(.hidden)
    .background(Palette.sidebarTint)
    .tint(Palette.accent)
    // Rows are navigation, so a click selects the row rather than its text.
    .textSelection(.disabled)
    .navigationSplitViewColumnWidth(min: 170, ideal: 214 * display.sheetScale)
  }

  func expanded(_ group: SidebarGroup) -> Binding<Bool> {
    Binding {
      !collapsed.split(separator: ",").contains(Substring(group.rawValue))
    } set: { open in
      var names = Set(collapsed.split(separator: ",").map(String.init))
      if open { names.remove(group.rawValue) } else { names.insert(group.rawValue) }
      collapsed = names.sorted().joined(separator: ",")
    }
  }

  func badge(_ item: SectionID) -> Int {
    switch item {
    case .doctor: return model.healthReport?.findings.count ?? 0
    case .trash: return model.library?.trash?.count ?? 0
    case .repo: return (model.repo?.incoming.count ?? 0) + (model.repo?.shareable.count ?? 0)
    case .context(let kind): return model.context?.items.filter { $0.kind == kind }.count ?? 0
    default: return 0
    }
  }

  @ViewBuilder func row(_ item: SectionID) -> some View {
    if case .link(let link) = item {
      // Untagged, so the row opens the page without changing the selection.
      Button {
        link.open()
      } label: {
        HStack {
          Label(item.sidebarTitle, systemImage: item.icon).scaledFont(.body).lineLimit(1)
          Spacer(minLength: 4)
          Image(systemName: "arrow.up.right").scaledFont(.caption)
            .foregroundStyle(.secondary)
        }.contentShape(Rectangle())
      }
      .buttonStyle(.plain).help(link.help)
    } else {
      Label(item.sidebarTitle, systemImage: item.icon)
        .scaledFont(.body).lineLimit(1)
        .tag(item).badge(badge(item))
    }
  }
}

/// Settings ▸ Sidebar: order and visibility of the sidebar tabs.
struct SidebarSettings: View {
  @Environment(\.display) private var display
  @AppStorage(SidebarLayout.orderKey) private var order = ""
  @AppStorage(SidebarLayout.hiddenKey) private var hidden = ""

  var body: some View {
    let layout = SidebarLayout(order: order, hidden: hidden)
    Form {
      Section {
        Text(
          "Use the arrows to move a tab up or down. Moving a tab past a group title moves it into that group. Clear a box to hide the tab. Changes apply right away."
        ).scaledFont(.callout).foregroundStyle(Palette.detail)
      }
      Section("Sidebar order") {
        ForEach(Array(layout.entries.enumerated()), id: \.element.id) { index, entry in
          row(layout, index, entry)
        }
      }
      HStack {
        Spacer()
        Button("Restore default sidebar") {
          order = ""
          hidden = ""
        }.disabled(layout == SidebarLayout())
      }
    }.workspaceForm().scaledControls()
  }

  func row(_ layout: SidebarLayout, _ index: Int, _ entry: SidebarEntry) -> some View {
    HStack(spacing: 10) {
      switch entry {
      case .group(let group):
        Text(group.title.uppercased()).scaledFont(.caption, weight: .bold)
          .foregroundStyle(Palette.detail)
      case .tab(let tab):
        Toggle(
          "Show " + tab.sidebarTitle,
          isOn: Binding {
            !layout.hidden.contains(tab.key)
          } set: { show in
            var next = layout
            if show { next.hidden.remove(tab.key) } else { next.hidden.insert(tab.key) }
            hidden = next.hiddenText
          }
        ).toggleStyle(.checkbox).labelsHidden().disabled(tab == .home)
          .help(tab == .home ? "Home is always shown." : "Show this tab in the sidebar.")
        Label(tab.sidebarTitle, systemImage: tab.icon).scaledFont(.body)
          .foregroundStyle(layout.hidden.contains(tab.key) ? Palette.detail : Palette.ink)
      }
      Spacer()
      arrow(layout, index, entry, up: true)
      arrow(layout, index, entry, up: false)
    }
  }

  func arrow(_ layout: SidebarLayout, _ index: Int, _ entry: SidebarEntry, up: Bool) -> some View {
    let name: String
    switch entry {
    case .group(let group): name = group.title + " group"
    case .tab(let tab): name = tab.sidebarTitle
    }
    return Button {
      var next = layout
      next.move(index, by: up ? -1 : 1)
      order = next.order
    } label: {
      Image(systemName: up ? "chevron.up" : "chevron.down").frame(width: 18 * display.textScale)
    }
    .buttonStyle(.borderless)
    .disabled(up ? index == 0 : index == layout.entries.count - 1)
    .help(up ? "Move up" : "Move down")
    .accessibilityLabel("Move " + name + (up ? " up" : " down"))
  }
}
