import AppKit
import HarnexitKit
import SwiftUI

/// Pages about Harnexit that open in the browser.
enum AboutLink: String, CaseIterable {
  case documentation
  case releaseNotes = "release-notes"
  case contribute

  var title: String {
    switch self {
    case .documentation: return "Documentation"
    case .releaseNotes: return "Release notes"
    case .contribute: return "Contribute"
    }
  }
  var icon: String {
    switch self {
    case .documentation: return "book"
    case .releaseNotes: return "newspaper"
    case .contribute: return "arrow.triangle.branch"
    }
  }
  var url: URL {
    switch self {
    case .documentation: return UpdateCheck.documentation
    case .releaseNotes: return UpdateCheck.releasesPage
    case .contribute: return UpdateCheck.contributing
    }
  }
  static func documentationURL(status: Int?, bundled: URL?) -> URL {
    if status == 200 { return UpdateCheck.documentation }
    return bundled ?? UpdateCheck.documentation
  }

  @MainActor func open() {
    guard self == .documentation else {
      NSWorkspace.shared.open(url)
      return
    }
    Task {
      let bundled = Bundle.main.url(
        forResource: "index", withExtension: "html", subdirectory: "Documentation")
      var request = URLRequest(url: url, timeoutInterval: 3)
      request.httpMethod = "HEAD"
      let configuration = URLSessionConfiguration.ephemeral
      configuration.timeoutIntervalForResource = 3
      let session = URLSession(configuration: configuration)
      defer { session.invalidateAndCancel() }
      let response = try? await session.data(for: request).1 as? HTTPURLResponse
      let status = response?.url == url ? response?.statusCode : nil
      NSWorkspace.shared.open(Self.documentationURL(status: status, bundled: bundled))
    }
  }

  var help: String {
    switch self {
    case .documentation: return "Open the Harnexit documentation in your browser"
    case .releaseNotes: return "Open the Harnexit releases on GitHub"
    case .contribute: return "Open the contributor guide on GitHub"
    }
  }
}

/// Small buttons for the About pages.
struct AboutLinks: View {
  var body: some View {
    HStack(spacing: 6) {
      ForEach(AboutLink.allCases, id: \.self) { link in
        Button {
          link.open()
        } label: {
          Label(link.title, systemImage: link.icon)
        }.help(link.help)
      }
    }
    .buttonStyle(HarnexitButtonStyle(compact: true)).fixedSize()
  }
}

/// Someone on Team Harnexit. A bio or link left out is simply not shown.
struct TeamMember: Identifiable {
  struct Link {
    let title: String
    let icon: String
    let url: URL
  }
  let name: String
  let role: String
  var bio: String?
  var links: [Link] = []
  var id: String { name }

  var initials: String {
    name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
  }

  static let all = [
    TeamMember(
      name: "Moshe Khorshidi", role: "Creator and developer",
      links: [
        Link(
          title: "GitHub", icon: "chevron.left.forwardslash.chevron.right",
          url: URL(string: "https://github.com/moshekhorshidi")!)
      ])
  ]
}

struct TeamView: View {
  @Environment(\.display) var display
  @Environment(\.openURL) var openURL

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: 16) {
          AppIconImage(size: 56 * display.textScale)
          VStack(alignment: .leading, spacing: 2) {
            Text("Team Harnexit")
              .font(
                .system(
                  size: (34 * display.textScale).rounded(),
                  weight: display.boldText ? .heavy : .bold)
              )
              .accessibilityAddTraits(.isHeader)
            Text("The people who make Harnexit.")
              .scaledFont(.title3).foregroundStyle(Palette.detail)
          }
          Spacer(minLength: 16)
          AboutLinks()
        }
        heading("Developer").padding(.top, 24)
        ForEach(TeamMember.all) { member in card(member).padding(.top, 10) }
        heading("About Harnexit").padding(.top, 24)
        facts.padding(.top, 10)
      }
      .padding(.horizontal, 28).padding(.vertical, 22)
      .frame(maxWidth: 980, alignment: .leading)
    }
  }

  func heading(_ title: String) -> some View {
    Text(title).scaledFont(.title2, weight: .bold).accessibilityAddTraits(.isHeader)
  }

  func card(_ member: TeamMember) -> some View {
    HStack(alignment: .top, spacing: 16) {
      Text(member.initials)
        .font(.system(size: (24 * display.textScale).rounded(), weight: .semibold))
        .foregroundStyle(Palette.accent)
        .frame(width: 64 * display.textScale, height: 64 * display.textScale)
        .background(Palette.control, in: Circle())
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(member.name).scaledFont(.title3, weight: .bold)
        Text(member.role).scaledFont(.callout).foregroundStyle(Palette.detail)
        if let bio = member.bio {
          Text(bio).scaledFont(.body).padding(.top, 4)
        }
        if !member.links.isEmpty {
          HStack(spacing: 6) {
            ForEach(member.links, id: \.url) { link in
              Button {
                openURL(link.url)
              } label: {
                Label(link.title, systemImage: link.icon)
              }
            }
          }
          .buttonStyle(HarnexitButtonStyle(compact: true)).fixedSize().padding(.top, 6)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(16)
    .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border))
  }

  var facts: some View {
    let copyright =
      Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String
      ?? "Copyright © 2026 Harnexit contributors. MIT License."
    let rows = [
      ("Version", AppInfo.version),
      ("License", "MIT"),
      ("Copyright", copyright),
      ("Built with", "Yams for YAML, MIT License"),
    ]
    return VStack(spacing: 0) {
      ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
        if index > 0 { Divider() }
        HStack(alignment: .firstTextBaseline) {
          Text(row.0).scaledFont(.body, weight: .semibold)
            .frame(width: 120 * display.textScale, alignment: .leading)
          Text(row.1).scaledFont(.body).foregroundStyle(Palette.detail)
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
      }
    }
    .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border))
  }
}
