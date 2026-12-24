import Foundation
import KeyboardShortcuts
import Observation
import ServiceManagement
import TympanCore
import TympanEngine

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

/// How long the history keeps a transcription (F5.3).
enum HistoryRetention: String, CaseIterable, Identifiable {
  /// The history is off: nothing new is kept.
  case none
  case week
  case month
  case unlimited

  var id: String { rawValue }

  var title: String {
    switch self {
    case .none: "Keep nothing"
    case .week: "7 days"
    case .month: "30 days"
    case .unlimited: "Forever"
    }
  }

  /// Entries older than this many days are removed; nil when nothing expires.
  var days: Int? {
    switch self {
    case .week: 7
    case .month: 30
    case .none, .unlimited: nil
    }
  }
}

/// When Tympan shows in the Dock and in the application switcher.
enum DockIcon: String, CaseIterable, Identifiable {
  case whenWindowOpen
  case always
  case never

  var id: String { rawValue }

  var title: String {
    switch self {
    case .whenWindowOpen: "When a window is open"
    case .always: "Always"
    case .never: "Never"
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
    static let modelChoice = "modelChoice"
    static let unloadAfterMinutes = "unloadAfterMinutes"
    static let historyRetention = "historyRetention"
    static let historyKeepsDictations = "historyKeepsDictations"
    static let historyKeepsLive = "historyKeepsLive"
    static let muteSpeakers = "muteSpeakers"
    static let onboardingCompleted = "onboardingCompleted"
    static let dockIcon = "dockIcon"
    static let tellsSpeakersApart = "tellsSpeakersApart"
    static let checksForUpdates = "checksForUpdates"
    static let glossary = "glossary"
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
  var modelChoice: ModelChoice {
    didSet { defaults.set(modelChoice.rawValue, forKey: Key.modelChoice) }
  }
  /// Minutes without use before the model is released; 0 keeps it loaded (F6.3).
  var unloadAfterMinutes: Int {
    didSet { defaults.set(unloadAfterMinutes, forKey: Key.unloadAfterMinutes) }
  }
  var historyRetention: HistoryRetention {
    didSet { defaults.set(historyRetention.rawValue, forKey: Key.historyRetention) }
  }
  /// Whether dictations go to the history, like transcribed files.
  var historyKeepsDictations: Bool {
    didSet { defaults.set(historyKeepsDictations, forKey: Key.historyKeepsDictations) }
  }
  /// Silences the Mac's output while dictating, so the microphone does not pick up a video or
  /// music playing aloud.
  /// Whether what was said during a live translation goes to the history.
  var historyKeepsLive: Bool {
    didSet { defaults.set(historyKeepsLive, forKey: Key.historyKeepsLive) }
  }
  var muteSpeakers: Bool {
    didSet { defaults.set(muteSpeakers, forKey: Key.muteSpeakers) }
  }
  var onboardingCompleted: Bool {
    didSet { defaults.set(onboardingCompleted, forKey: Key.onboardingCompleted) }
  }
  var dockIcon: DockIcon {
    didSet { defaults.set(dockIcon.rawValue, forKey: Key.dockIcon) }
  }
  /// The last answer to "Tell speakers apart", asked each time a recording starts. Off at
  /// first: it downloads its own models the first time.
  var tellsSpeakersApart: Bool {
    didSet { defaults.set(tellsSpeakersApart, forKey: Key.tellsSpeakersApart) }
  }
  /// Asks the website once a day whether a more recent version exists.
  var checksForUpdates: Bool {
    didSet { defaults.set(checksForUpdates, forKey: Key.checksForUpdates) }
  }
  /// The terms written the user's way in every transcript, kept as JSON.
  var glossary: [GlossaryEntry] {
    didSet { defaults.set(try? JSONEncoder().encode(glossary), forKey: Key.glossary) }
  }
  /// Set when the system refuses to change the login item.
  var launchAtLoginError: String?

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    defaults.register(defaults: [
      Key.soundsEnabled: true, Key.overlayEnabled: true, Key.historyKeepsDictations: true,
      Key.historyKeepsLive: true, Key.checksForUpdates: true,
    ])
    dictationMode =
      defaults.string(forKey: Key.dictationMode).flatMap(DictationMode.init) ?? .hold
    insertionMode =
      defaults.string(forKey: Key.insertionMode).flatMap(InsertionMode.init) ?? .paste
    microphoneUID = defaults.string(forKey: Key.microphoneUID) ?? ""
    soundsEnabled = defaults.bool(forKey: Key.soundsEnabled)
    overlayEnabled = defaults.bool(forKey: Key.overlayEnabled)
    modelChoice =
      defaults.string(forKey: Key.modelChoice).flatMap(ModelChoice.init) ?? .multilingual
    unloadAfterMinutes = max(0, defaults.integer(forKey: Key.unloadAfterMinutes))
    historyRetention =
      defaults.string(forKey: Key.historyRetention).flatMap(HistoryRetention.init) ?? .month
    historyKeepsDictations = defaults.bool(forKey: Key.historyKeepsDictations)
    historyKeepsLive = defaults.bool(forKey: Key.historyKeepsLive)
    muteSpeakers = defaults.bool(forKey: Key.muteSpeakers)
    onboardingCompleted = defaults.bool(forKey: Key.onboardingCompleted)
    dockIcon = defaults.string(forKey: Key.dockIcon).flatMap(DockIcon.init) ?? .whenWindowOpen
    tellsSpeakersApart = defaults.bool(forKey: Key.tellsSpeakersApart)
    checksForUpdates = defaults.bool(forKey: Key.checksForUpdates)
    glossary =
      defaults.data(forKey: Key.glossary).flatMap {
        try? JSONDecoder().decode([GlossaryEntry].self, from: $0)
      } ?? []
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
