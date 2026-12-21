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

/// Shows Tympan in the Dock and in the application switcher while one of its windows is open.
///
/// A menu bar app has no Dock icon, so a window that slips behind other applications cannot be
/// reached with Command-Tab or the Dock. With a window open Tympan behaves like a regular
/// application; with none it is a menu bar icon only.
@MainActor
enum DockPresence {
  private static var observers: [NSObjectProtocol] = []

  static func start() {
    guard observers.isEmpty else { return }
    update()
    let center = NotificationCenter.default
    for name in [
      NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification,
      NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification,
    ] {
      observers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { _ in
          // On the next turn a closing window is gone.
          DispatchQueue.main.async { MainActor.assumeIsolated { update() } }
        })
    }
  }

  /// Applies the "Dock icon" setting to the windows open right now.
  static func update() {
    let hasWindow = NSApp.windows.contains {
      $0.styleMask.contains(.titled) && !($0 is NSPanel) && ($0.isVisible || $0.isMiniaturized)
    }
    let wanted: NSApplication.ActivationPolicy =
      switch AppModel.shared.settings.dockIcon {
      case .always: .regular
      case .never: .accessory
      case .whenWindowOpen: hasWindow ? .regular : .accessory
      }
    if NSApp.activationPolicy() != wanted { NSApp.setActivationPolicy(wanted) }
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

/// Tells whether the window of a view can be seen: false once it is closed, minimized or fully
/// covered, so that what only matters on screen, such as a clock, stops while nobody looks.
private struct WindowVisibility: NSViewRepresentable {
  @Binding var isVisible: Bool

  final class Probe: NSView {
    var report: (Bool) -> Void = { _ in }
    private var observer: NSObjectProtocol?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if let observer { NotificationCenter.default.removeObserver(observer) }
      observer = nil
      guard let window else { return report(false) }
      observer = NotificationCenter.default.addObserver(
        forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.tell() }
      }
      tell()
    }

    private func tell() {
      report(window?.occlusionState.contains(.visible) ?? false)
    }
  }

  func makeNSView(context: Context) -> Probe {
    let probe = Probe()
    probe.report = { visible in
      // Outside the update of the view that is being made.
      DispatchQueue.main.async { if isVisible != visible { isVisible = visible } }
    }
    return probe
  }

  func updateNSView(_ view: Probe, context: Context) {}
}

extension View {
  /// Follows whether the window of this view can be seen.
  func windowVisibility(_ isVisible: Binding<Bool>) -> some View {
    background(WindowVisibility(isVisible: isVisible))
  }
}
