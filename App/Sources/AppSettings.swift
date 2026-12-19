import Foundation
import KeyboardShortcuts
import Observation
import ServiceManagement

extension KeyboardShortcuts.Name {
  /// The global dictation shortcut (F1.1). Default: Option-Space.
  @MainActor static let dictation = Self("dictation", default: .init(.space, modifiers: [.option]))
  /// Escape, registered only while listening (F1.3).
  @MainActor static let cancelDictation = Self("cancelDictation", default: .init(.escape))
}

enum DictationMode: String, CaseIterable, Identifiable {
  /// Listening lasts as long as the shortcut is held down.
  case hold
  /// One press starts, the next one stops.
  case toggle

  var id: String { rawValue }

  var title: String {
    switch self {
    case .hold: "Hold to talk"
    case .toggle: "Press to start and stop"
    }
  }
}

enum InsertionMode: String, CaseIterable, Identifiable {
  case paste
  case copyOnly

  var id: String { rawValue }

  var title: String {
    switch self {
    case .paste: "Paste at the cursor"
    case .copyOnly: "Copy only"
    }
  }
}

/// User settings, stored in the standard macOS preferences (PRD, section 7).
@MainActor
@Observable
final class AppSettings {
  private enum Key {
    static let dictationMode = "dictationMode"
    static let insertionMode = "insertionMode"
    static let microphoneUID = "microphoneUID"
    static let soundsEnabled = "soundsEnabled"
    static let overlayEnabled = "overlayEnabled"
    static let onboardingCompleted = "onboardingCompleted"
  }

  @ObservationIgnored private let defaults: UserDefaults

  var dictationMode: DictationMode {
    didSet { defaults.set(dictationMode.rawValue, forKey: Key.dictationMode) }
  }
  var insertionMode: InsertionMode {
    didSet { defaults.set(insertionMode.rawValue, forKey: Key.insertionMode) }
  }
  /// Empty for the system default input.
  var microphoneUID: String {
    didSet { defaults.set(microphoneUID, forKey: Key.microphoneUID) }
  }
  var soundsEnabled: Bool {
    didSet { defaults.set(soundsEnabled, forKey: Key.soundsEnabled) }
  }
  /// The pill at the bottom of the screen while dictating.
  var overlayEnabled: Bool {
    didSet { defaults.set(overlayEnabled, forKey: Key.overlayEnabled) }
  }
  var onboardingCompleted: Bool {
    didSet { defaults.set(onboardingCompleted, forKey: Key.onboardingCompleted) }
  }
  /// Set when the system refuses to change the login item.
  var launchAtLoginError: String?

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    defaults.register(defaults: [Key.soundsEnabled: true, Key.overlayEnabled: true])
    dictationMode =
      defaults.string(forKey: Key.dictationMode).flatMap(DictationMode.init) ?? .hold
    insertionMode =
      defaults.string(forKey: Key.insertionMode).flatMap(InsertionMode.init) ?? .paste
    microphoneUID = defaults.string(forKey: Key.microphoneUID) ?? ""
    soundsEnabled = defaults.bool(forKey: Key.soundsEnabled)
    overlayEnabled = defaults.bool(forKey: Key.overlayEnabled)
    onboardingCompleted = defaults.bool(forKey: Key.onboardingCompleted)
  }

  var launchAtLogin: Bool {
    get { SMAppService.mainApp.status == .enabled }
    set {
      do {
        if newValue {
          try SMAppService.mainApp.register()
        } else {
          try SMAppService.mainApp.unregister()
        }
        launchAtLoginError = nil
      } catch {
        launchAtLoginError = error.localizedDescription
      }
    }
  }
}
