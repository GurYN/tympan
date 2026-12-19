import AppKit
import SwiftUI

/// Brings Tympan's windows in front of other applications.
///
/// An app without a Dock icon is rarely the active one, so its windows open behind whatever the
/// user is working in unless they are ordered front explicitly.
@MainActor
enum WindowPresenter {
  /// Call after asking SwiftUI to open a window: it exists a moment later.
  static func bringForward() {
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(100))
      // The cooperative `activate()` is refused when another app is in use; a menu bar app has
      // no other way to come forward on request.
      NSApp.activate(ignoringOtherApps: true)
      let windows = NSApp.windows.filter {
        $0.isVisible && $0.styleMask.contains(.titled) && $0.canBecomeKey
      }
      for window in windows { window.orderFrontRegardless() }
      (NSApp.keyWindow ?? windows.last)?.makeKeyAndOrderFront(nil)
    }
  }
}

/// Centers the window on the screen the first time it shows, and brings it forward.
private struct PresentedWindow: NSViewRepresentable {
  final class Probe: NSView {
    private var presented = false

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let window, !presented else { return }
      presented = true
      // On the next turn the window has the size of its content.
      DispatchQueue.main.async {
        window.center()
        WindowPresenter.bringForward()
      }
    }
  }

  func makeNSView(context: Context) -> Probe { Probe() }
  func updateNSView(_ view: Probe, context: Context) {}
}

extension View {
  /// For the root view of a window: centered and in front when it first opens.
  func presentedInFront() -> some View {
    background(PresentedWindow())
  }
}
