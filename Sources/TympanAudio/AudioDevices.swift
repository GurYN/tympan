import CoreAudio
import Foundation

/// An audio input the user can pick for dictation (F1.8).
public struct AudioInputDevice: Identifiable, Hashable, Sendable {
  public let id: AudioDeviceID
  /// Stable across restarts and reconnections, unlike `id`.
  public let uid: String
  public let name: String
}

public enum AudioDevices {
  /// Devices that have at least one input stream.
  public static func inputDevices() -> [AudioInputDevice] {
    deviceIDs().compactMap { id in
      guard hasInputStreams(id), let uid = string(id, kAudioDevicePropertyDeviceUID),
        let name = string(id, kAudioObjectPropertyName)
      else { return nil }
      return AudioInputDevice(id: id, uid: uid, name: name)
    }
  }

  public static func device(withUID uid: String) -> AudioInputDevice? {
    inputDevices().first { $0.uid == uid }
  }

  private static func address(
    _ selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
  ) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }

  private static func deviceIDs() -> [AudioDeviceID] {
    var address = address(kAudioHardwarePropertyDevices)
    let system = AudioObjectID(kAudioObjectSystemObject)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else {
      return []
    }
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else {
      return []
    }
    return ids
  }

  private static func hasInputStreams(_ id: AudioDeviceID) -> Bool {
    var address = address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
    var size: UInt32 = 0
    return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
  }

  private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector)
    -> String?
  {
    var address = address(selector)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let status = withUnsafeMutablePointer(to: &value) { pointer in
      AudioObjectGetPropertyData(id, &address, 0, nil, &size, pointer)
    }
    guard status == noErr, let value else { return nil }
    return value.takeRetainedValue() as String
  }
}
