import CoreAudio
import Foundation

/// A process known to the audio system.
public struct AudioProcess: Sendable, Equatable {
  public var processID: Int32
  /// Empty when the process has no bundle.
  public var bundleID: String
  /// True while the process is sending sound to an output device.
  public var isPlaying: Bool
}

/// Which processes are playing sound right now, as Core Audio reports it (F3.1).
///
/// Reading this needs no permission. A browser plays through a helper process: its bundle
/// identifier starts with the browser's.
public enum AudioProcesses {
  public static func all() -> [AudioProcess] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var address = address(kAudioHardwarePropertyProcessObjectList)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0
    else { return [] }
    var objects = [AudioObjectID](
      repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr
    else { return [] }

    return objects.compactMap { object in
      guard let processID: Int32 = value(object, kAudioProcessPropertyPID) else { return nil }
      let playing: UInt32 = value(object, kAudioProcessPropertyIsRunningOutput) ?? 0
      return AudioProcess(
        processID: processID, bundleID: string(object, kAudioProcessPropertyBundleID),
        isPlaying: playing != 0)
    }
  }

  /// True when one of the playing processes is this application or one of its helpers.
  public static func isPlaying(
    processID: Int32, bundleID: String?, among processes: [AudioProcess]
  ) -> Bool {
    processes.contains { process in
      guard process.isPlaying else { return false }
      if process.processID == processID { return true }
      guard let bundleID, !bundleID.isEmpty else { return false }
      return process.bundleID == bundleID || process.bundleID.hasPrefix(bundleID + ".")
    }
  }

  private static func address(_ selector: AudioObjectPropertySelector)
    -> AudioObjectPropertyAddress
  {
    AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
  }

  private static func value<Value: BitwiseCopyable>(
    _ object: AudioObjectID, _ selector: AudioObjectPropertySelector
  ) -> Value? {
    var address = address(selector)
    var size = UInt32(MemoryLayout<Value>.size)
    let pointer = UnsafeMutablePointer<Value>.allocate(capacity: 1)
    defer { pointer.deallocate() }
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, pointer) == noErr,
      size == UInt32(MemoryLayout<Value>.size)
    else { return nil }
    return pointer.pointee
  }

  private static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector)
    -> String
  {
    var address = address(selector)
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    var reference: Unmanaged<CFString>?
    let status = withUnsafeMutablePointer(to: &reference) {
      AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
    }
    guard status == noErr, let reference else { return "" }
    return reference.takeRetainedValue() as String
  }
}
