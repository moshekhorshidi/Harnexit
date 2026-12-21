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
  let content = Workspace(section: .home)
    .overlay(alignment: .leading) {
      // NavigationSplitView's sidebar lives in a separate compositing layer.
      WorkspaceSidebar(section: .constant(.home))
        .frame(width: 218).background(Palette.sidebar)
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
