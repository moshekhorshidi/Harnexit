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
  model.context = try discoverContext(home: fixture)
  model.home = URL(fileURLWithPath: "/Example workspace")
  _ = NSApplication.shared
  model.healthReport = try WorkspaceDoctor.scan(
    home: fixture, installations: model.installations, context: #require(model.context),
    managedRoot: fixture)
  NSApp.applicationIconImage = NSImage(
    contentsOf: fixture.deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("macos/Icon/AppIcon.icns"))
  let content = HStack(spacing: 0) {
    WorkspaceSidebar(section: .constant(.home)).frame(width: 218).background(Palette.sidebar)
    HomeView(section: .constant(.home), open: {}).workspaceSurface()
  }
  .environmentObject(model).environment(
    \.colorScheme, .light
  ).environment(\.controlActiveState, .key)
  let view = NSHostingView(
    rootView: content.frame(
      width: 1280, height: 920))
  final class PreviewWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
  }
  let window = PreviewWindow(
    contentRect: NSRect(x: 0, y: 0, width: 1280, height: 920),
    styleMask: [.titled, .closable, .miniaturizable, .resizable],
    backing: .buffered, defer: false)
  window.contentView = view
  window.title = "Harnexit"
  window.appearance = NSAppearance(named: .aqua)
  window.center()
  window.makeKeyAndOrderFront(nil)
  defer { window.orderOut(nil) }
  window.displayIfNeeded()
  RunLoop.current.run(until: Date().addingTimeInterval(0.4))
  view.layoutSubtreeIfNeeded()
  let frame = try #require(view.superview)
  let detail = frame.bounds
  let bitmap = try #require(frame.bitmapImageRepForCachingDisplay(in: detail))
  frame.cacheDisplay(in: detail, to: bitmap)
  let png = try #require(bitmap.representation(using: .png, properties: [:]))
  try png.write(to: URL(fileURLWithPath: destination))
  let demo = try Model.createDemo()
  defer { try? FileManager.default.removeItem(at: demo) }
  model.healthReport = try WorkspaceDoctor.scan(
    home: demo, installations: discover(home: demo), context: discoverContext(home: demo),
    managedRoot: demo)
  let repairView = NSHostingView(
    rootView: RepairsView().environmentObject(model).environment(\.colorScheme, .light))
  repairView.frame = NSRect(x: 0, y: 0, width: 728, height: 566)
  window.contentView = nil
  window.setContentSize(NSSize(width: 728, height: 566))
  window.contentView = repairView
  window.setContentSize(repairView.frame.size)
  window.displayIfNeeded()
  RunLoop.current.run(until: Date().addingTimeInterval(0.25))
  repairView.layoutSubtreeIfNeeded()
  let shot = try #require(repairView.bitmapImageRepForCachingDisplay(in: repairView.bounds))
  repairView.cacheDisplay(in: repairView.bounds, to: shot)
  try #require(shot.representation(using: .png, properties: [:])).write(
    to: URL(fileURLWithPath: destination).deletingLastPathComponent().appendingPathComponent(
      "repairs.png"))
  let card = HStack(spacing: 30) {
    VStack(alignment: .leading, spacing: 25) {
      Text("Harnexit").font(.system(size: 84, weight: .bold))
      Text("Manage coding agent skills, rules and settings on your Mac.").font(
        .system(size: 36, weight: .medium)
      ).fixedSize(horizontal: false, vertical: true)
    }.frame(width: 400, alignment: .leading).foregroundStyle(.white)
    Image(nsImage: NSImage(data: png)!).resizable().aspectRatio(contentMode: .fit).frame(width: 760)
      .clipShape(RoundedRectangle(cornerRadius: 18))
  }.padding(.leading, 45).frame(width: 1280, height: 640, alignment: .leading).background(
    Color(red: 0.05, green: 0.21, blue: 0.23)
  )
  let renderer = ImageRenderer(content: card)
  let image = try #require(renderer.cgImage)
  let social = try #require(
    NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
  try social.write(
    to: URL(fileURLWithPath: destination).deletingLastPathComponent().appendingPathComponent(
      "social-preview.png"))
}

@Test @MainActor func homeUsesFullWidthInWideWindows() throws {
  _ = NSApplication.shared
  let model = Model()
  model.home = URL(fileURLWithPath: "/Example workspace")
  let view = NSHostingView(
    rootView: HomeView(section: .constant(.home), open: {})
      .environmentObject(model).workspaceSurface().frame(width: 1320, height: 600))
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 1320, height: 600), styleMask: [.borderless],
    backing: .buffered, defer: false)
  window.contentView = view
  window.layoutIfNeeded()
  view.layoutSubtreeIfNeeded()
  func scrollView(in parent: NSView) -> NSScrollView? {
    if let scroll = parent as? NSScrollView { return scroll }
    for child in parent.subviews {
      if let scroll = scrollView(in: child) { return scroll }
    }
    return nil
  }
  let scroll = try #require(scrollView(in: view))
  #expect(abs(scroll.bounds.width - view.bounds.width) < 2)
}
