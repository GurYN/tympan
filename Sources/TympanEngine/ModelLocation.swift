import Foundation

/// Where to find the model folder on disk.
public enum ModelLocation {
  public static let environmentKey = "TYMPAN_MODEL_DIR"
  public static let defaultModelName = "Phonon-2.5-CoreML"

  /// `~/Library/Application Support/Tympan/models/` (PRD, section 7).
  public static var modelsDirectory: URL {
    let base =
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(
        "Library/Application Support")
    return base.appendingPathComponent("Tympan/models", isDirectory: true)
  }

  /// Order: explicit path, `TYMPAN_MODEL_DIR` variable, default location.
  public static func resolve(
    explicit: String? = nil,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> URL {
    if let explicit, !explicit.isEmpty {
      return URL(fileURLWithPath: (explicit as NSString).expandingTildeInPath)
    }
    if let fromEnvironment = environment[environmentKey], !fromEnvironment.isEmpty {
      return URL(fileURLWithPath: (fromEnvironment as NSString).expandingTildeInPath)
    }
    return modelsDirectory.appendingPathComponent(defaultModelName, isDirectory: true)
  }
}
