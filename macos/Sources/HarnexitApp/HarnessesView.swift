import HarnexitKit
import SwiftUI

struct SkillInventoryFilter {
  var harness: Harness?
  var query = ""
  var sharedOnly = false

  struct Group: Identifiable {
    let installation: Installation
    let skills: [SkillLocation]
    var id: Harness { installation.harness }
  }

  struct Result {
    let groups: [Group]
    let readers: [String: [Harness]]
    let total: Int
    let matching: Int
    let shared: Int
  }

  func apply(to installations: [Installation]) -> Result {
    var readers = [String: [Harness]]()
    var files = Set<String>()
    for row in installations {
      for skill in row.skills {
        readers[skill.id, default: []].append(row.harness)
        if !skill.linked { files.insert(skill.id) }
      }
    }
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    var matches = Set<String>()
    let groups = installations.compactMap { row -> Group? in
      guard harness == nil || harness == row.harness else { return nil }
      let skills = row.skills.filter { skill in
        (term.isEmpty || skill.id.matchesSearch(term))
          && (!sharedOnly || (readers[skill.id]?.count ?? 0) > 1)
      }
      matches.formUnion(skills.filter { !$0.linked }.map(\.id))
      if skills.isEmpty && row.issues.isEmpty && (!term.isEmpty || sharedOnly) { return nil }
      return Group(installation: row, skills: skills)
    }
    return Result(
      groups: groups, readers: readers, total: files.count,
      matching: matches.count, shared: files.filter { (readers[$0]?.count ?? 0) > 1 }.count)
  }
}

struct HarnessesView: View {
  @EnvironmentObject private var model: Model
  @Environment(\.display) private var display
  @ViewState private var filter = SkillInventoryFilter()
  @ViewState private var expansion = HarnessExpansion()

  var navigate: ((SectionID) -> Void)?
  init(harness: Harness? = nil, path: String = "", navigate: ((SectionID) -> Void)? = nil) {
    self.navigate = navigate
    _filter = ViewState(initialValue: SkillInventoryFilter(harness: harness, query: path))
    var initial = HarnessExpansion()
    initial.search(path)
    _expansion = ViewState(initialValue: initial)
  }

  var body: some View {
    let result = filter.apply(to: model.installations)
    let visible = Set(result.groups.map(\.id))
    let expand = visible.isSubset(of: expansion.collapsed)
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        TextField("Find a skill or path", text: $filter.query).workspaceField()
        Picker("Harness", selection: $filter.harness) {
          Text("All harnesses").tag(Harness?.none)
          ForEach(Harness.allCases) { Text($0.rawValue).tag(Harness?.some($0)) }
        }.workspacePicker().labelsHidden().fixedSize()
        Toggle("Shared only", isOn: $filter.sharedOnly)
          .help("Show paths visible to more than one harness")
      }
      HStack {
        Text("\(result.matching) of \(result.total) skill files · \(result.shared) shared overall")
          .scaledFont(.callout, weight: .semibold)
          .help("Each SKILL.md path counts once across harnesses. Links are excluded.")
        Spacer()
        Button(expand ? "Expand all" : "Collapse all") {
          if expand {
            expansion.collapsed.subtract(visible)
          } else {
            expansion.collapsed.formUnion(visible)
          }
        }.disabled(visible.isEmpty)
      }
      Divider()
      if result.groups.isEmpty {
        ContentUnavailableView {
          Label("No matching skills", systemImage: "magnifyingglass")
        } actions: {
          Button("Clear filters") { filter = SkillInventoryFilter() }
        }
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(result.groups) { group in
              let row = group.installation
              let closed = expansion.collapsed.contains(group.id)
              Button {
                if closed {
                  expansion.collapsed.remove(group.id)
                } else {
                  expansion.collapsed.insert(group.id)
                }
              } label: {
                HStack {
                  Image(systemName: closed ? "chevron.right" : "chevron.down").frame(width: 14)
                  Text(group.id.rawValue).scaledFont(.headline)
                  if !row.issues.isEmpty {
                    Label("Partial scan", systemImage: "exclamationmark.triangle").foregroundStyle(
                      Palette.warningInk)
                  }
                  Spacer()
                  Text(group.skills.count == 1 ? "1 entry" : "\(group.skills.count) entries")
                    .scaledFont(.callout).foregroundStyle(Palette.detail)
                }.padding(.vertical, 6).contentShape(Rectangle())
              }.buttonStyle(.plain).textSelection(.disabled)
                .accessibilityValue(closed ? "Collapsed" : "Expanded")
              if !closed {
                if let navigate {
                  HStack {
                    Button("Install skills…") { model.adding = .sources(group.id) }
                    Menu("View context") {
                      ForEach(ContextKind.allCases, id: \.self) { kind in
                        let count =
                          model.context?.items.filter {
                            $0.kind == kind && $0.readers.contains(group.id)
                          }.count ?? 0
                        if count > 0 {
                          Button(kind.title + " (" + String(count) + ")") {
                            model.contextTool = group.id
                            navigate(.context(kind))
                          }
                        }
                      }
                      Divider()
                      Button("MCP servers") { navigate(.mcp) }
                    }.fixedSize()
                  }.padding(.leading, 18)
                }
                ForEach(row.issues, id: \.self) { issue in
                  Label(issue.path + " · " + issue.message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Palette.warningInk)
                }
                if group.skills.isEmpty && row.issues.isEmpty {
                  Text(row.present ? "No installed skills" : "Skills folder absent")
                    .scaledFont(.callout).foregroundStyle(Palette.detail).padding(.leading, 22)
                }
                // Scope repeated physical paths to the harness displaying them.
                LazyVStack(alignment: .leading, spacing: 6) {
                  ForEach(group.skills) { skill in
                    skillRow(skill, group.id, result.readers[skill.id] ?? [])
                  }
                }
              }
              Divider()
            }
          }
        }
      }
    }.padding()
      .onChange(of: filter.query) { _, query in
        expansion.search(query)
      }
  }

  private func skillRow(_ skill: SkillLocation, _ harness: Harness, _ readers: [Harness])
    -> some View
  {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(skill.name).scaledFont(.headline)
        Text(skill.id).font(display.pathFont).foregroundStyle(Palette.detail).lineLimit(1)
          .truncationMode(.middle).help(skill.id)
      }
      Spacer(minLength: 0)
      if skill.linked {
        Text("Linked · unmanaged").scaledFont(.caption)
      } else if skill.path.contains("/") {
        Text("Nested · inventory only").scaledFont(.caption)
      } else {
        ViewThatFits(in: .horizontal) {
          Text(readers.count > 1 ? "Shared by \(readers.count)" : "Only here")
            .scaledFont(.caption).foregroundStyle(Palette.detail).fixedSize()
          EmptyView()
        }.help(readers.map(\.rawValue).joined(separator: ", "))
        Button("Review import") {
          model.plan([skill.name], harness, false, source: skill.root)
        }.fixedSize()
      }
    }.padding(.vertical, display.density.rowPadding).groupedRow()
  }
}

struct HarnessExpansion {
  var collapsed = Set(Harness.allCases)
  private var saved: Set<Harness>?
  mutating func search(_ query: String) {
    if query.isEmpty {
      collapsed = saved ?? collapsed
      saved = nil
    } else {
      saved = saved ?? collapsed
      collapsed.removeAll()
    }
  }
}
