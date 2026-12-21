import AppKit
import HarnexitKit
import SwiftUI
import Testing

@testable import HarnexitApp

// Render the real window against repository fixtures only. The optional PNG
// comes from the app view hierarchy and never captures the user's desktop.
@Test @MainActor func inventoryWindow() throws {
  guard let destination = ProcessInfo.processInfo.environment["HARNEXIT_FIXTURE_SCREENSHOT"] else {
    return
  }
  let fixture = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("tests/fixtures/home")
  let model = Model()
  model.installations = try discover(home: fixture)
  model.home = URL(fileURLWithPath: "/Example workspace")
  _ = NSApplication.shared
  let view = NSHostingView(
    rootView: Workspace(section: .harnesses).environmentObject(model).frame(
      width: 1000, height: 660))
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 1000, height: 660), styleMask: [.titled, .resizable],
    backing: .buffered, defer: false)
  window.contentView = view
  window.title = "Harnexit"
  window.appearance = NSAppearance(named: .aqua)
  window.displayIfNeeded()
  RunLoop.current.run(until: Date().addingTimeInterval(0.4))
  view.layoutSubtreeIfNeeded()
  let detail = NSRect(x: 214, y: 0, width: 786, height: 660)
  let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: detail))
  view.cacheDisplay(in: detail, to: bitmap)
  let png = try #require(bitmap.representation(using: .png, properties: [:]))
  try png.write(to: URL(fileURLWithPath: destination))
}
