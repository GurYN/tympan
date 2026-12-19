import SwiftUI

@main
struct TympanApp: App {
  @State private var model = AppModel()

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

    Window("Welcome to Tympan", id: WindowID.onboarding) {
      OnboardingView(model: model)
        .presentedInFront()
    }
    .windowResizability(.contentSize)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)

    Window("About Tympan", id: WindowID.about) {
      AboutView()
        .presentedInFront()
    }
    .windowResizability(.contentSize)
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
  }
}

enum WindowID {
  static let onboarding = "onboarding"
  static let about = "about"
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

    Button(model.status == .listening ? "Stop Dictation" : "Start Dictation") {
      model.toggleDictation()
    }
    .disabled(!model.canToggleDictation)

    Divider()

    Button("Transcribe a File…") {}
      .disabled(true)
    Button("Transcribe an Application…") {}
      .disabled(true)
    Button("History") {}
      .disabled(true)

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

    Divider()

    Button("Quit Tympan") {
      NSApp.terminate(nil)
    }
    .keyboardShortcut("q")
  }
}
