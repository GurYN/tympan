import AppKit
import SwiftUI

/// The window that starts a recording: choose an application, or the entire system (F3.1).
struct CapturePickerView: View {
  let model: AppModel
  @Environment(\.dismissWindow) private var dismissWindow

  @State private var targets: [CaptureSession.Target] = []
  @State private var choice: CaptureSession.Target.ID = CaptureSession.Target.system.id

  private var session: CaptureSession { model.capture }

  var body: some View {
    Group {
      if session.state == .needsPermission {
        permission
      } else {
        picker
      }
    }
    .frame(minWidth: 380, minHeight: 360)
  }

  private var picker: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Choose what to transcribe")
        .font(.headline)
        .padding(12)
      List(targets, selection: Binding(get: { choice }, set: { choice = $0 ?? choice })) {
        target in
        HStack(spacing: 8) {
          icon(for: target)
            .frame(width: 20, height: 20)
          Text(target.name)
        }
        .tag(target.id)
      }
      .listStyle(.inset)
      if case .failed(let message) = session.state {
        Text(message)
          .font(.callout)
          .foregroundStyle(.red)
          .padding([.horizontal, .top], 12)
      }
      HStack {
        Text(
          session.isActive
            ? "A recording is running. Stop it from the pill at the bottom of the screen."
            : "Only sound is recorded, never the image. Stop when you want: the text goes to "
              + "the history."
        )
        .font(.callout)
        .foregroundStyle(.secondary)
        Spacer()
        Button("Start") {
          guard let target = targets.first(where: { $0.id == choice }) else { return }
          Task {
            if await session.start(target) { dismissWindow(id: WindowID.capture) }
          }
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!model.models.canTranscribe || session.isActive)
      }
      .padding(12)
    }
    .task {
      // The list follows applications as they open and quit.
      while !Task.isCancelled {
        targets = CaptureSession.availableTargets()
        if !targets.contains(where: { $0.id == choice }) {
          choice = CaptureSession.Target.system.id
        }
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }

  @ViewBuilder private func icon(for target: CaptureSession.Target) -> some View {
    if let processID = target.processID,
      let image = NSRunningApplication(processIdentifier: processID)?.icon
    {
      Image(nsImage: image).resizable()
    } else {
      Image(systemName: "speaker.wave.2")
        .foregroundStyle(.secondary)
    }
  }

  private var permission: some View {
    ContentUnavailableView {
      Label("Allow audio recording", systemImage: "lock.shield")
    } description: {
      Text(
        "To hear another application, macOS asks for the \"Screen & System Audio Recording\" "
          + "permission. Tympan records sound only, never the image. After allowing it, quit "
          + "and reopen Tympan.")
    } actions: {
      Button("Open System Settings…") {
        if let url = URL(
          string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        {
          NSWorkspace.shared.open(url)
        }
      }
      Button("Back") { session.reset() }
    }
    .padding()
  }
}

/// The pill shown at the bottom of the screen while an application is recorded: what is
/// recorded, for how long, and a Stop button (F3.4).
///
/// Unlike the dictation pill it takes clicks, but never the focus.
@MainActor
final class CapturePill {
  private let model: AppModel
  private var panel: NSPanel?

  init(model: AppModel) {
    self.model = model
  }

  func show() {
    let panel = panel ?? makePanel()
    self.panel = panel
    let pointer = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
    if let area = screen?.visibleFrame {
      panel.setFrameOrigin(
        NSPoint(x: area.midX - CapturePillView.size.width / 2, y: area.minY + 56))
    }
    panel.alphaValue = 1
    panel.orderFrontRegardless()
  }

  func hide() {
    panel?.orderOut(nil)
  }

  private func makePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: NSRect(origin: .zero, size: CapturePillView.size),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .statusBar
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.isMovableByWindowBackground = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.contentView = NSHostingView(rootView: CapturePillView(model: model))
    return panel
  }
}

private struct CapturePillView: View {
  static let size = CGSize(width: 340, height: 64)

  let model: AppModel
  private var session: CaptureSession { model.capture }

  var body: some View {
    HStack(spacing: 10) {
      if session.state == .finishing {
        ProgressView().controlSize(.small)
        Text("Transcribing the end…")
        Spacer(minLength: 0)
      } else {
        Circle()
          .fill(.red)
          .frame(width: 9, height: 9)
        HStack(spacing: 3) {
          ForEach(session.levels.indices, id: \.self) { index in
            Capsule().frame(width: 3, height: 4 + CGFloat(session.levels[index]) * 18)
          }
        }
        .frame(height: 22)
        .animation(.easeOut(duration: 0.08), value: session.levels)
        TimelineView(.periodic(from: .now, by: 1)) { context in
          let elapsed = context.date.timeIntervalSince(session.startedAt ?? context.date)
          Text("\(session.target?.name ?? "") · \(Formatting.clock(elapsed))")
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.middle)
        }
        Spacer(minLength: 0)
        Button {
          Task { await session.stop() }
        } label: {
          Label("Stop", systemImage: "stop.fill")
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.white.opacity(0.18), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(session.state != .recording)
        .help("Stop recording and transcribe")
      }
    }
    .font(.callout.weight(.medium))
    .foregroundStyle(.white)
    .padding(.horizontal, 16)
    .frame(height: 42)
    .background(.black.opacity(0.8), in: Capsule())
    .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
    .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
    .frame(width: Self.size.width, height: Self.size.height)
    .environment(\.colorScheme, .dark)
  }
}
