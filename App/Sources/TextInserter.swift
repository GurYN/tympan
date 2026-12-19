import AppKit
import ApplicationServices

/// Puts dictated text at the cursor of the active application (F1.4, F1.5).
@MainActor
enum TextInserter {
  enum Outcome: Equatable {
    case pasted
    case copied
  }

  /// Whether Tympan may post keystrokes, which the simulated paste needs.
  static var isAccessibilityGranted: Bool { AXIsProcessTrusted() }

  /// Shows the system dialog that leads to the Accessibility settings.
  static func requestAccessibility() {
    let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(options)
  }

  static func openAccessibilitySettings() {
    let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    if let url = URL(string: address) { NSWorkspace.shared.open(url) }
  }

  /// Copies the text, pastes it with a simulated Command-V, then restores the pasteboard.
  /// Without Accessibility access, or in copy-only mode, the text stays on the pasteboard.
  static func insert(_ text: String, mode: InsertionMode) -> Outcome {
    let pasteboard = NSPasteboard.general
    guard mode == .paste, isAccessibilityGranted else {
      pasteboard.clearContents()
      pasteboard.setString(text, forType: .string)
      return .copied
    }

    let saved = snapshot(of: pasteboard)
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
    // The text only passes through the pasteboard: clipboard managers that follow the
    // nspasteboard.org convention do not keep it.
    pasteboard.setData(
      Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
    let written = pasteboard.changeCount
    postCommandV()

    Task {
      // Leave the target application time to read the pasteboard before putting it back.
      try? await Task.sleep(for: .milliseconds(500))
      guard pasteboard.changeCount == written else { return }
      pasteboard.clearContents()
      if !saved.isEmpty { pasteboard.writeObjects(saved) }
    }
    return .pasted
  }

  /// A copy of every item on the pasteboard, in all its types.
  private static func snapshot(of pasteboard: NSPasteboard) -> [NSPasteboardItem] {
    (pasteboard.pasteboardItems ?? []).map { item in
      let copy = NSPasteboardItem()
      for type in item.types {
        if let data = item.data(forType: type) { copy.setData(data, forType: type) }
      }
      return copy
    }
  }

  private static func postCommandV() {
    let keyV: CGKeyCode = 9
    let source = CGEventSource(stateID: .combinedSessionState)
    for keyDown in [true, false] {
      let event = CGEvent(keyboardEventSource: source, virtualKey: keyV, keyDown: keyDown)
      event?.flags = .maskCommand
      event?.post(tap: .cgAnnotatedSessionEventTap)
    }
  }
}
