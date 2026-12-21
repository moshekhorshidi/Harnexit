import AppKit
import SwiftUI

/// Decorations only. Temporary layout attributes never enter the saved file or undo history.
struct CodeEditor: NSViewRepresentable {
  @Binding var text: String
  let original: String
  let title: String
  @Environment(\.display) var display

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    let view = scroll.documentView as! NSTextView
    scroll.drawsBackground = false
    view.drawsBackground = false
    view.isRichText = false
    view.importsGraphics = false
    view.allowsUndo = true
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    view.isAutomaticSpellingCorrectionEnabled = false
    view.isContinuousSpellCheckingEnabled = false
    view.isAutomaticLinkDetectionEnabled = false
    view.textColor = NSColor(Palette.ink)
    view.insertionPointColor = NSColor(Palette.ink)
    view.setAccessibilityLabel(title)
    view.string = text
    view.delegate = context.coordinator
    context.coordinator.decorate(view)
    DispatchQueue.main.async { [weak view] in
      guard let view else { return }
      view.window?.makeFirstResponder(view)
    }
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let view = scroll.documentView as? NSTextView else { return }
    context.coordinator.editor = self
    let weight: NSFont.Weight = display.boldText ? .semibold : .regular
    let font =
      display.editorMonospaced
      ? NSFont.monospacedSystemFont(ofSize: display.editorFontSize, weight: weight)
      : NSFont.systemFont(ofSize: display.editorFontSize, weight: weight)
    if view.font != font { view.font = font }
    view.isEditable = context.environment.isEnabled
  }

  @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
    var editor: CodeEditor
    var pending: Task<Void, Never>?
    init(_ editor: CodeEditor) { self.editor = editor }
    func textDidChange(_ notification: Notification) {
      guard let view = notification.object as? NSTextView else { return }
      editor.text = view.string
      decorate(view)
    }

    func decorate(_ view: NSTextView) {
      pending?.cancel()
      let source = view.string
      let original = editor.original
      pending = Task { [weak view] in
        do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
        let marks = await EditorMarks.make(source, original: original)
        guard !Task.isCancelled, let view, !view.hasMarkedText(),
          let layout = view.layoutManager
        else { return }
        let all = NSRange(location: 0, length: source.utf16.count)
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
        for range in marks.changed {
          layout.addTemporaryAttribute(
            .backgroundColor, value: NSColor(Palette.change), forCharacterRange: range)
        }
        for (range, kind) in marks.tokens {
          let color: Color =
            switch kind {
            case .heading: Palette.added
            case .key: Palette.syntaxKey
            case .literal: Palette.syntaxLiteral
            case .comment: Palette.detail
            }
          layout.addTemporaryAttribute(
            .foregroundColor, value: NSColor(color), forCharacterRange: range)
        }
      }
    }
  }
}

struct EditorMarks: Sendable {
  enum Kind: Sendable { case heading, key, literal, comment }
  var changed: [NSRange] = []
  var tokens: [(NSRange, Kind)] = []

  static let rules: [(String, Kind)] = [
    (#"^\h*(?:#{1,6}\h+.*|---|\[[^\]]+\])$"#, .heading),
    (#"\x22[^\x22\r\n]*\x22|`[^`\r\n]+`|\b(?:true|false|null|[0-9]+)\b"#, .literal),
    (#"^\h*(?:\x22[^\x22\r\n]+\x22|[A-Za-z_][\w.-]*)\h*(?=[:=])"#, .key),
    (#"^\h*//.*$"#, .comment),
  ]

  static func make(_ source: String, original: String) async -> Self {
    var result = Self()
    guard source.utf8.count <= 262144 else { return result }
    let all = NSRange(location: 0, length: source.utf16.count)
    for (pattern, kind) in rules {
      guard let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
      else { continue }
      regex.enumerateMatches(in: source, range: all) { match, _, stop in
        if result.tokens.count >= 5000 {
          stop.pointee = true
        } else if let match {
          result.tokens.append((match.range, kind))
        }
      }
    }
    guard !source.utf8.elementsEqual(original.utf8) else { return result }
    let lines = source.components(separatedBy: "\n")
    let old = original.components(separatedBy: "\n")
    var offset = 0
    // Bound worst-case diff work for large pastes.
    var inserted = Set<Int>()
    if lines.count + old.count <= 2000 {
      for change in lines.difference(from: old) {
        if case .insert(let i, _, _) = change { inserted.insert(i) }
      }
    } else {
      for i in lines.indices where !old.indices.contains(i) || lines[i] != old[i] {
        inserted.insert(i)
      }
    }
    for (i, line) in lines.enumerated() {
      let length = line.utf16.count
      if inserted.contains(i), length > 0 {
        result.changed.append(NSRange(location: offset, length: length))
      }
      offset += length + 1
    }
    return result
  }
}
