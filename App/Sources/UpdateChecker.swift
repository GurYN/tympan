import AppKit
import OSLog
import Observation
import TympanCore

/// Asks the website, once a day, whether a more recent Tympan exists. It reads one small file
/// and sends nothing; the new version is downloaded by hand, from the website.
@MainActor
@Observable
final class UpdateChecker {
  enum State: Equatable {
    case unknown
    case checking
    case upToDate
    case available(String)
    case failed
  }

  private(set) var state: State = .unknown
  private(set) var lastChecked: Date?
  /// The page that says what is new in the more recent version, when the website names one.
  private(set) var notes: URL?

  /// The more recent version, when there is one.
  var availableVersion: String? {
    if case .available(let version) = state { version } else { nil }
  }

  static let website = URL(string: "https://tympan.vincidev.com/")!
  private static let file = URL(string: "https://tympan.vincidev.com/latest.json")!
  private static let interval: TimeInterval = 24 * 3600
  private static let lastCheckedKey = "updateLastChecked"

  @ObservationIgnored private let settings: AppSettings
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private var round: Task<Void, Never>?
  @ObservationIgnored private let log = Logger(
    subsystem: "com.vincidev.tympan", category: "updates")

  init(settings: AppSettings, defaults: UserDefaults = .standard) {
    self.settings = settings
    self.defaults = defaults
    lastChecked = defaults.object(forKey: Self.lastCheckedKey) as? Date
  }

  static var installedVersion: String {
    #if DEBUG
      // To see the notice of a new version while developing.
      if let pretended = ProcessInfo.processInfo.environment["TYMPAN_PRETEND_VERSION"] {
        return pretended
      }
    #endif
    return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
  }

  /// Checks at launch, then once a day, as long as the setting is on.
  func start() {
    round?.cancel()
    guard settings.checksForUpdates else {
      state = .unknown
      return
    }
    round = Task { [weak self] in
      while !Task.isCancelled {
        await self?.check()
        try? await Task.sleep(for: .seconds(Self.interval))
      }
    }
  }

  /// Asks the website once, whatever the setting: the "Check Now" button.
  func check() async {
    guard state != .checking else { return }
    state = .checking
    let release = await Self.fetch()
    lastChecked = .now
    defaults.set(lastChecked, forKey: Self.lastCheckedKey)
    notes = nil
    guard let release else {
      state = .failed
      log.info("Update check: the website did not answer")
      return
    }
    if release.isNewer(than: Self.installedVersion) {
      state = .available(release.version)
      notes = release.notes
      log.info("Update check: version \(release.version, privacy: .public) is available")
    } else {
      state = .upToDate
    }
  }

  /// Opens the website, where the download is.
  func openDownloadPage() {
    NSWorkspace.shared.open(Self.website)
  }

  /// Opens the page that says what is new, in the browser.
  func openNotes() {
    if let notes { NSWorkspace.shared.open(notes) }
  }

  /// Reads the file: no cookie, no cache, nothing kept, and nothing accepted but a small
  /// answer over https.
  private static func fetch() async -> Release? {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 15
    configuration.timeoutIntervalForResource = 30
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.httpShouldSetCookies = false
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    #if DEBUG
      // To see the notice of a version file that is not on the website yet.
      if let local = ProcessInfo.processInfo.environment["TYMPAN_LATEST_FILE"] {
        return (try? Data(contentsOf: URL(fileURLWithPath: local))).flatMap(Release.parse)
      }
    #endif
    guard let (data, response) = try? await session.data(from: file),
      let http = response as? HTTPURLResponse, http.statusCode == 200,
      http.url?.scheme == "https", data.count <= 16_384
    else { return nil }
    return Release.parse(data)
  }
}
