import SwiftUI

@main
struct TympanApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  @State private var model = AppModel.shared

  var body: some Scene {
    MenuBarExtra {
      MenuContent(model: model)
    } label: {
      MenuBarLabel(model: model)
    }

    Settings {
      SettingsView(model: model)
        .presentedInFront()
    }
    .windowStyle(.hiddenTitleBar)

    Window("Welcome to Tympan", id: WindowID.onboarding) {
      OnboardingView(model: model)
        .presentedInFront()
    }
    .windowStyle(.hiddenTitleBar)
    .windowResizability(.contentSize)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
    // Opening a file with Tympan must not open this window: the app delegate handles it.
    .handlesExternalEvents(matching: [])

    Window("Tympan", id: WindowID.library) {
      LibraryView(model: model)
        .presentedInFront()
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 980, height: 620)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
    // Opening a file with Tympan must not open this window: the app delegate handles it.
    .handlesExternalEvents(matching: [])

    Window("Transcribe an Application", id: WindowID.capture) {
      CapturePickerView(model: model)
        .presentedInFront()
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 420, height: 460)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
    // Opening a file with Tympan must not open this window: the app delegate handles it.
    .handlesExternalEvents(matching: [])

    // One window a transcript: the subtitles of two videos can be worked on side by side.
    Window("Video", id: WindowID.video) {
      TranscriptVideoView(player: model.transcriptPlayer)
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 480, height: 270)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
    .handlesExternalEvents(matching: [])

    WindowGroup("Subtitles", id: WindowID.subtitles, for: Int64.self) { $entry in
      if let entry {
        SubtitleEditorView(model: model, entry: entry)
          .presentedInFront()
      }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1240, height: 820)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
    // Opening a file with Tympan must not open this window: the app delegate handles it.
    .handlesExternalEvents(matching: [])

    Window("About Tympan", id: WindowID.about) {
      AboutView()
        .presentedInFront()
    }
    .windowStyle(.hiddenTitleBar)
    .windowResizability(.contentSize)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
    // Opening a file with Tympan must not open this window: the app delegate handles it.
    .handlesExternalEvents(matching: [])
  }
}

/// Files opened with Tympan, from the Finder or with `open -a Tympan file.m4a`, join the queue.
final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ notification: Notification) {
    DockPresence.start()
  }

  /// A click on the Dock icon with no window open shows the main window.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if !hasVisibleWindows {
      AppModel.shared.openWindow(WindowID.library)
      WindowPresenter.bringForward()
    }
    return true
  }

  func applicationWillTerminate(_ notification: Notification) {
    AppModel.shared.restoreSpeakers()
    AppModel.shared.live.keepBeforeQuitting()
  }

  func application(_ application: NSApplication, open urls: [URL]) {
    AppModel.shared.transcribeFiles(urls.filter(\.isFileURL))
  }
}

enum WindowID {
  static let onboarding = "onboarding"
  static let about = "about"
  /// The window that starts a recording of application audio.
  static let capture = "capture"
  /// The main window: file queue and history.
  static let library = "library"
  /// The subtitle editor of a history entry.
  static let subtitles = "subtitles"
  /// The video of the transcript shown, out of the bar that plays it.
  static let video = "video"
}

/// The menu bar icon: one symbol per state (F4.3).
struct MenuBarLabel: View {
  let model: AppModel
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Image(nsImage: model.statusIcon.image)
      .accessibilityLabel(model.statusDescription)
      .task {
        // The label exists from launch, unlike the menu: the place to show the first-run window.
        model.openWindow = { openWindow(id: $0) }
        // Files passed at launch arrived before this view existed.
        if !model.files.jobs.isEmpty {
          openWindow(id: WindowID.library)
          WindowPresenter.bringForward()
        }
        StatusItemDrop.install { model.transcribeFiles($0) }
        if model.needsOnboarding {
          openWindow(id: WindowID.onboarding)
        }
      }
  }
}

/// The menu (F4.2). Entries for later milestones are present but disabled.
struct MenuContent: View {
  let model: AppModel
  @Environment(\.openWindow) private var openWindow
  @Environment(\.openSettings) private var openSettings

  var body: some View {
    if let notice = model.menuNotice {
      Text(notice)
      Divider()
    }
    if let version = model.updates.availableVersion {
      Button("Version \(version) Is Available…") { model.updates.openDownloadPage() }
      if model.updates.notes != nil {
        Button("What's New in Version \(version)…") { model.updates.openNotes() }
      }
      Divider()
    }

    Button(model.status == .listening ? "Stop Dictation" : "Start Dictation") {
      model.toggleDictation(fromMenu: true)
    }
    .disabled(!model.canToggleDictation)

    Divider()

    Button("Transcribe a File…") {
      // With no file chosen the window still opens: files can be dropped on it.
      let urls = FilePanels.chooseAudioFiles(settings: model.settings)
      model.files.add(urls, tellsSpeakersApart: model.settings.tellsSpeakersApart)
      openWindow(id: WindowID.library)
      WindowPresenter.bringForward()
    }
    if model.capture.isActive {
      Button("Stop Transcribing \(model.capture.target?.name ?? "the Application")") {
        Task { await model.capture.stop() }
      }
    } else {
      Button("Transcribe an Application…") {
        openWindow(id: WindowID.capture)
        WindowPresenter.bringForward()
      }
    }
    if model.live.isActive {
      Button("Stop the Live Translation") { Task { await model.live.stop() } }
    } else {
      Button("Live Translation…") { model.livePanel.show() }
    }
    Button("History") {
      openWindow(id: WindowID.library)
      WindowPresenter.bringForward()
    }

    Divider()

    Button("Settings…") {
      openSettings()
      WindowPresenter.bringForward()
    }
    .keyboardShortcut(",")
    Button("About Tympan") {
      openWindow(id: WindowID.about)
      WindowPresenter.bringForward()
    }

    Button("Buy Me a Coffee") { Support.open() }
    Divider()

    Button("Quit Tympan") {
      NSApp.terminate(nil)
    }
    .keyboardShortcut("q")
  }
}
