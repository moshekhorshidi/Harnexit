import Foundation
import SkillInventory
import Testing

@testable import HarnexitApp

@Suite struct SidebarLayoutTests {
  @Test func documentationOpensGitHubPages() {
    #expect(
      AboutLink.documentation.url.absoluteString == "https://moshekhorshidi.github.io/Harnexit/")
  }

  @Test func shortSidebarLabelsPreservePageTitles() {
    #expect(SectionID.doctor.sidebarTitle == "Health")
    #expect(SectionID.doctor.title == "Workspace Health")
    #expect(SectionID.repo.sidebarTitle == "Git Sync")
    #expect(SectionID.repo.title == "Harnexit Git Sync")
    #expect(SectionID.search.sidebarTitle == SectionID.search.title)
  }

  @Test func defaultOrderGroupsTheTabs() {
    let layout = SidebarLayout()
    #expect(layout.order.isEmpty)
    let sections = layout.sections
    #expect(sections.map(\.group) == [nil, .workspace, .context, .about])
    #expect(sections[0].tabs == [.home, .doctor])
    #expect(
      sections[1].tabs == [.harnesses, .library, .projects, .mcp, .repo, .search, .trash])
    #expect(sections[2].tabs == ContextKind.allCases.map(SectionID.context))
    #expect(
      sections[3].tabs == [.link(.documentation), .link(.releaseNotes), .link(.contribute), .team])
    #expect(
      sections[3].tabs.map(\.key) == [
        "link.documentation", "link.release-notes", "link.contribute", "team",
      ])
  }

  @Test func movingPastAGroupTitleChangesTheGroup() {
    var layout = SidebarLayout()
    let doctor = layout.entries.firstIndex(of: .tab(.doctor))!
    layout.move(doctor, by: 1)
    #expect(layout.sections[0].tabs == [.home])
    #expect(layout.sections[1].tabs.first == .doctor)
    // Moving the Context title above Trash puts Trash at the top of Context.
    let context = layout.entries.firstIndex(of: .group(.context))!
    layout.move(context, by: -1)
    #expect(layout.sections[2].tabs.first == .trash)
    // The saved order restores the same layout; out-of-range moves do nothing.
    let saved = SidebarLayout(order: layout.order)
    #expect(saved.entries == layout.entries)
    layout.move(0, by: -1)
    layout.move(layout.entries.count - 1, by: 1)
    #expect(layout.entries == saved.entries)
  }

  @Test func savedOrdersSurviveNewAndUnknownTabs() {
    // An older order without Trash and Commands, plus a name this version doesn't know.
    let old = "group.context,context.rules,mcp,home,group.workspace,library,removed,library"
    let layout = SidebarLayout(order: old)
    #expect(Set(layout.entries.map(\.key)) == Set(SidebarLayout.standard.map(\.key)))
    #expect(layout.entries.count == SidebarLayout.standard.count)
    // Missing tabs follow the tab before them by default: Instructions,
    // Subagents and Hooks come after the Context title, Commands after Rules.
    let kinds: [ContextKind] = [.instructions, .subagents, .hooks, .rules, .commands]
    #expect(
      Array(layout.entries.prefix(6)) == [.group(.context)] + kinds.map { .tab(.context($0)) })
    // Git Sync, Search and Trash follow MCP servers, as they do by default.
    let mcp = layout.entries.firstIndex(of: .tab(.mcp))!
    #expect(Array(layout.entries[mcp + 1...mcp + 3]) == [.tab(.repo), .tab(.search), .tab(.trash)])
  }

  @Test func hiddenTabsLeaveTheSidebarButHomeStays() {
    let layout = SidebarLayout(hidden: "home,trash,context.memory")
    #expect(layout.hidden == ["trash", "context.memory"])
    #expect(!layout.sections.flatMap(\.tabs).contains(.trash))
    #expect(!layout.sections.flatMap(\.tabs).contains(.context(.memory)))
    #expect(layout.sections[0].tabs == [.home, .doctor])
    // A group with every tab hidden disappears.
    let all = SectionID.workspace.map(\.key).joined(separator: ",")
    #expect(SidebarLayout(hidden: all).sections.map(\.group) == [nil, .context, .about])
  }
}

@Test func sidebarProvidesDistinctDestinationsBeforeOpeningAFolder() {
  let tabs =
    SectionID.workspace.filter { $0 != .repo } + ContextKind.allCases.map(SectionID.context)
  let prompts = tabs.compactMap(\.workspacePrompt)
  #expect(Set(prompts).count == tabs.count)
  for tab in [SectionID.home, .repo, .team] {
    #expect(tab.workspacePrompt == nil)
  }
}

@Test func paletteKeyboardNavigation() {
  let items = PaletteCommand.filtered("", canRefresh: false, busy: false)
  #expect(PaletteCommand.next(in: items, current: .page(.home), down: true) == .page(.doctor))
  #expect(PaletteCommand.next(in: items, current: .page(.doctor), down: false) == .page(.home))
  #expect(PaletteCommand.next(in: items, current: items.first, down: false) == items.first)
  #expect(PaletteCommand.next(in: items, current: items.last, down: true) == .demo)
  #expect(!items.contains(.refresh))
  #expect(
    PaletteCommand.filtered("workspace", canRefresh: true, busy: false).suffix(2) == [
      .refresh, .demo,
    ])
  #expect(PaletteCommand.next(in: [], current: .demo, down: true) == nil)
}
