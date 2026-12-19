import AppKit

/// Accepts files dropped on the menu bar icon (F2.2).
///
/// SwiftUI's `MenuBarExtra` has no drop support, so a transparent view is added over the status
/// item's button. It only takes drags: clicks go through to the button.
@MainActor
enum StatusItemDrop {
  private static var isInstalled = false

  /// Call once the menu bar icon exists.
  static func install(onDrop: @escaping ([URL]) -> Void) {
    guard !isInstalled else { return }
    for window in NSApp.windows where window.className.contains("StatusBar") {
      guard let button = statusButton(in: window.contentView) else { continue }
      let target = DropTarget(frame: button.bounds)
      target.autoresizingMask = [.width, .height]
      target.onDrop = onDrop
      button.addSubview(target)
      isInstalled = true
      return
    }
  }

  private static func statusButton(in view: NSView?) -> NSView? {
    guard let view else { return nil }
    if view is NSStatusBarButton { return view }
    for subview in view.subviews {
      if let found = statusButton(in: subview) { return found }
    }
    return nil
  }

  private final class DropTarget: NSView {
    var onDrop: ([URL]) -> Void = { _ in }

    override init(frame: NSRect) {
      super.init(frame: frame)
      registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
      fatalError("init(coder:) is not used")
    }

    // Clicks belong to the status item's button.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func urls(from sender: NSDraggingInfo) -> [URL] {
      let objects = sender.draggingPasteboard.readObjects(
        forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
      return (objects as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
      urls(from: sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
      let dropped = urls(from: sender)
      guard !dropped.isEmpty else { return false }
      onDrop(dropped)
      return true
    }
  }
}
