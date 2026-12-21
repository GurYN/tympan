import AppKit
import SwiftUI

/// A small pill at the bottom of the screen while Tympan listens or transcribes.
///
/// It never takes the focus: the text still goes to the application the user is dictating
/// into. It lets clicks through, except when the dictation was started from the menu: the pill
/// then has a Stop button, as no key is held to end it.
@MainActor
final class DictationOverlay {
  private let model: AppModel
  private var panel: NSPanel?

  init(model: AppModel) {
    self.model = model
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.followDesktop() }
    }
  }

  func show() {
    var panel = panel ?? makePanel()
    let wasVisible = panel.isVisible
    panel.ignoresMouseEvents = !takesClicks
    place(panel)
    if !wasVisible { panel.alphaValue = 0 }
    panel.orderFrontRegardless()
    var fadesIn = !wasVisible
    if !panel.isOnActiveSpace {
      // macOS can keep a panel on the desktop it first showed on, whatever its collection
      // behavior says: a new panel shows on the desktop in use.
      panel.orderOut(nil)
      panel = makePanel()
      panel.ignoresMouseEvents = !takesClicks
      place(panel)
      panel.alphaValue = 0
      panel.orderFrontRegardless()
      fadesIn = true
    }
    self.panel = panel
    guard fadesIn else { return }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.15
      panel.animator().alphaValue = 1
    }
  }

  /// Only while its Stop button shows: once transcribing, clicks go through again.
  private var takesClicks: Bool {
    model.dictationShowsStop && model.status == .listening
  }

  /// Brings a pill that is showing along when the user changes desktop.
  private func followDesktop() {
    guard let panel, panel.isVisible, !panel.isOnActiveSpace else { return }
    show()
  }

  func hide() {
    guard let panel, panel.isVisible else { return }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.2
      panel.animator().alphaValue = 0
    } completionHandler: {
      Task { @MainActor in
        // A new dictation may have started during the fade.
        if panel.alphaValue == 0 { panel.orderOut(nil) }
      }
    }
  }

  private func makePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: NSRect(origin: .zero, size: OverlayView.size),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .statusBar
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.contentView = NSHostingView(rootView: OverlayView(model: model))
    return panel
  }

  /// Bottom center of the screen the pointer is on.
  private func place(_ panel: NSPanel) {
    let pointer = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
    guard let area = screen?.visibleFrame else { return }
    panel.setFrameOrigin(
      // Above the recording pill when an application is being recorded.
      NSPoint(
        x: area.midX - OverlayView.size.width / 2,
        y: area.minY + (model.capture.isActive ? 112 : 56)))
  }
}

private struct OverlayView: View {
  static let size = CGSize(width: 300, height: 64)

  let model: AppModel

  var body: some View {
    HStack(spacing: 10) {
      Image(nsImage: model.statusIcon.image)
        .renderingMode(.template)
      switch model.status {
      case .transcribing:
        ProgressView().controlSize(.small)
        Text("Transcribing…")
      default:
        LevelBars(levels: model.audioLevels)
        if model.dictationShowsStop {
          Button {
            model.endDictation()
          } label: {
            Label("Stop", systemImage: "stop.fill")
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .background(.white.opacity(0.18), in: Capsule())
          }
          .buttonStyle(.plain)
          .help("Stop and insert the text")
        }
      }
    }
    .font(.callout.weight(.medium))
    .foregroundStyle(.white)
    .padding(.horizontal, 16)
    .frame(height: 40)
    .background(.black.opacity(0.78), in: Capsule())
    .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
    .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
    .frame(width: Self.size.width, height: Self.size.height)
    .environment(\.colorScheme, .dark)
    // One element that says the state, unless there is a button to reach.
    .accessibilityElement(children: model.dictationShowsStop ? .contain : .ignore)
    .accessibilityLabel(model.statusDescription)
  }
}

/// The last audio levels, oldest on the left: the bars move with the voice.
private struct LevelBars: View {
  let levels: [Float]

  var body: some View {
    HStack(spacing: 3) {
      ForEach(levels.indices, id: \.self) { index in
        Capsule()
          .frame(width: 3, height: 4 + CGFloat(levels[index]) * 20)
      }
    }
    .frame(height: 24)
    .animation(.easeOut(duration: 0.08), value: levels)
  }
}
