import Foundation

/// The folder where Core ML keeps what the Neural Engine prepared for an application.
///
/// A window being prepared lives in a temporary folder of about 300 MB, named after the process
/// preparing it. When that process ends first, the preparation starts over at the next launch and
/// the folder stays behind: nothing in the system removes it.
public enum NeuralEngineCache {
  /// The cache of the application with this bundle identifier.
  public static func directory(bundleIdentifier: String) -> URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent(bundleIdentifier)
      .appendingPathComponent("com.apple.e5rt.e5bundlecache")
  }

  /// Removes the folders left by preparations whose process is gone, and returns how many.
  /// Folders of a running process are kept: it may still be preparing.
  @discardableResult
  public static func removeInterrupted(
    in directory: URL, isRunning: (Int32) -> Bool = NeuralEngineCache.isRunning
  ) -> Int {
    let files = FileManager.default
    var removed = 0
    // The layout is <system build>/<model key>/<bundle>.
    for build in children(of: directory) {
      for key in children(of: build) {
        for item in children(of: key) {
          guard let process = interruptedProcess(in: item.lastPathComponent), !isRunning(process)
          else { continue }
          if (try? files.removeItem(at: item)) != nil { removed += 1 }
        }
      }
    }
    return removed
  }

  /// The process named by a temporary folder such as `<hash>.tmp.20066_531184570240.bundle`.
  static func interruptedProcess(in name: String) -> Int32? {
    guard let marker = name.range(of: ".tmp.") else { return nil }
    return Int32(name[marker.upperBound...].prefix { $0.isNumber })
  }

  public static func isRunning(_ process: Int32) -> Bool {
    // Signal 0 only asks whether the process exists; EPERM means it does, under another user.
    kill(process, 0) == 0 || errno == EPERM
  }

  private static func children(of directory: URL) -> [URL] {
    (try? FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil, options: [])) ?? []
  }
}
