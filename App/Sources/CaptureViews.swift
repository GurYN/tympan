import AppKit
import SwiftUI
import TympanAudio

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
    .frame(minWidth: 400, minHeight: 500)
    .themedWindow()
  }

  private var playing: [CaptureSession.Target] { targets.filter(\.isPlaying) }
  private var others: [CaptureSession.Target] {
    targets.filter { !$0.isPlaying && $0.processID != nil }
  }

  private var picker: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Record an application")
        .font(.system(size: 20, weight: .bold))
        .padding(.horizontal, 20)
        .padding(.top, 38)
      Text("Choose what to listen to. Only sound is recorded, never the image.")
        .font(.system(size: 12.5))
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 10)

      ScrollView {
        LazyVStack(alignment: .leading, spacing: 4) {
          row(.system)
          if !playing.isEmpty {
            sectionTitle("Playing sound now")
            ForEach(playing) { row($0) }
          }
          if !others.isEmpty {
            sectionTitle(playing.isEmpty ? "Applications" : "Other applications")
            ForEach(others) { row($0) }
          }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
      }

      Rectangle().fill(Theme.stroke).frame(height: 1)
      Toggle(isOn: Bindable(model.settings).tellsSpeakersApart) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Tell speakers apart")
            .font(.system(size: 13, weight: .semibold))
          Text(
            "Says who talks, once the recording stops, and keeps the sound with the "
              + "transcript so you can listen again. Worked out on this Mac; the first time, "
              + "Tympan downloads about 20 MB of models."
          )
          .font(.system(size: 11.5))
          .foregroundStyle(Theme.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .toggleStyle(.switch)
      .tint(Theme.accent)
      .padding(.horizontal, 20)
      .padding(.vertical, 12)
      .disabled(session.isActive)

      Rectangle().fill(Theme.stroke).frame(height: 1)
      HStack(spacing: 12) {
        Group {
          if case .failed(let message) = session.state {
            Text(message).foregroundStyle(Theme.danger)
          } else if session.isActive {
            Text("A recording is running. Stop it from the pill at the bottom of the screen.")
          } else {
            Text("Stop when you want: the text opens in the main window.")
          }
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        Spacer()
        Button {
          guard let target = targets.first(where: { $0.id == choice }) else { return }
          Task {
            if await session.start(
              target, tellsSpeakersApart: model.settings.tellsSpeakersApart)
            {
              dismissWindow(id: WindowID.capture)
            }
          }
        } label: {
          Label("Start", systemImage: "record.circle")
        }
        .buttonStyle(PrimaryButtonStyle())
        .keyboardShortcut(.defaultAction)
        .disabled(!model.models.canTranscribe || session.isActive)
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 14)
    }
    .task {
      // The list follows applications as they open, quit, and start or stop playing.
      while !Task.isCancelled {
        targets = CaptureSession.availableTargets()
        if !targets.contains(where: { $0.id == choice }) {
          choice = CaptureSession.Target.system.id
        }
        try? await Task.sleep(for: .seconds(1.5))
      }
    }
  }

  private func sectionTitle(_ title: String) -> some View {
    Text(title.uppercased())
      .font(.system(size: 10.5, weight: .semibold))
      .kerning(0.8)
      .foregroundStyle(Theme.textTertiary)
      .padding(.horizontal, 8)
      .padding(.top, 12)
      .padding(.bottom, 2)
  }

  private func row(_ target: CaptureSession.Target) -> some View {
    SelectableRow(isSelected: choice == target.id) {
      HStack(spacing: 10) {
        icon(for: target)
          .frame(width: 26, height: 26)
        VStack(alignment: .leading, spacing: 1) {
          Text(target.name).font(.system(size: 13, weight: .semibold))
          if target.processID == nil {
            Text("Everything this Mac plays")
              .font(.system(size: 11.5))
              .foregroundStyle(Theme.textSecondary)
          }
        }
        Spacer()
        if target.isPlaying {
          Image(systemName: "speaker.wave.2.fill")
            .font(.system(size: 11))
            .foregroundStyle(Theme.accent)
            .symbolEffect(.variableColor.iterative)
            .help("Playing sound now")
        }
      }
    }
    .onTapGesture { choice = target.id }
  }

  @ViewBuilder private func icon(for target: CaptureSession.Target) -> some View {
    if let processID = target.processID,
      let image = NSRunningApplication(processIdentifier: processID)?.icon
    {
      Image(nsImage: image).resizable()
    } else {
      SymbolBadge(symbol: "speaker.wave.2.fill", tint: Theme.accent, size: 26)
    }
  }

  private var permission: some View {
    VStack(spacing: 14) {
      SymbolBadge(symbol: "lock.shield.fill", tint: Theme.accent, size: 56)
      Text("Allow audio recording")
        .font(.system(size: 20, weight: .bold))
      Text(
        "To hear another application, macOS asks for the \"Screen & System Audio Recording\" "
          + "permission. Tympan records sound only, never the image. After allowing it, quit "
          + "and reopen Tympan."
      )
      .font(.system(size: 13))
      .foregroundStyle(Theme.textSecondary)
      .multilineTextAlignment(.center)
      .frame(maxWidth: 330)
      Button("Open System Settings…") {
        if let url = URL(
          string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        {
          NSWorkspace.shared.open(url)
        }
      }
      .buttonStyle(PrimaryButtonStyle())
      Button("Back") { session.reset() }
        .buttonStyle(TileButtonStyle())
    }
    .padding(28)
    .padding(.top, 20)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.followDesktop() }
    }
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
    present(panel)
  }

  /// Shows the panel on the desktop in use.
  private func present(_ panel: NSPanel) {
    panel.alphaValue = 1
    panel.orderFrontRegardless()
    guard !panel.isOnActiveSpace else { return }
    // macOS can keep a panel on the desktop it first showed on, whatever its collection
    // behavior says: a new panel, at the same place, shows on the desktop in use.
    panel.orderOut(nil)
    let fresh = makePanel()
    fresh.setFrameOrigin(panel.frame.origin)
    self.panel = fresh
    fresh.orderFrontRegardless()
  }

  /// Brings the pill along when the user changes desktop, where they left it.
  private func followDesktop() {
    guard let panel, panel.isVisible, !panel.isOnActiveSpace else { return }
    present(panel)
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
      if session.state == .finishing || session.state == .tellingSpeakersApart {
        ProgressView().controlSize(.small)
        Text(
          session.state == .finishing ? "Transcribing the end…" : "Telling speakers apart…")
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
