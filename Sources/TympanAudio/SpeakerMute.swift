import CoreAudio
import Foundation

/// Silences the Mac's output while dictating, then puts it back as it was.
///
/// With a video or music playing aloud, the microphone hears the speakers and the engine
/// transcribes them along with the voice. Muting the output for the time of a dictation is the
/// one remedy with no effect on the recording itself.
public final class SpeakerMute: @unchecked Sendable {
  private let lock = NSLock()
  private var undo: (() -> Void)?

  public init() {}

  /// True when the current output device can be silenced.
  public var isAvailable: Bool {
    guard let device = Self.defaultOutputDevice() else { return false }
    return Self.isSettable(device, Self.muteAddress) || Self.isSettable(device, Self.volumeAddress)
  }

  /// Silences the output, unless it already is. Does nothing on a second call.
  public func mute() {
    lock.withLock {
      guard undo == nil, let device = Self.defaultOutputDevice() else { return }
      if Self.isSettable(device, Self.muteAddress),
        let muted: UInt32 = Self.read(device, Self.muteAddress)
      {
        // Already muted by the user: nothing to do, and nothing to undo afterwards.
        guard muted == 0 else { return }
        if Self.write(device, Self.muteAddress, UInt32(1)) {
          undo = { _ = Self.write(device, Self.muteAddress, UInt32(0)) }
        }
      } else if Self.isSettable(device, Self.volumeAddress),
        let volume: Float32 = Self.read(device, Self.volumeAddress), volume > 0
      {
        // No mute switch on this device: bring the volume to zero instead.
        if Self.write(device, Self.volumeAddress, Float32(0)) {
          undo = { _ = Self.write(device, Self.volumeAddress, volume) }
        }
      }
    }
  }

  /// Puts the output back as `mute()` found it.
  public func restore() {
    let action = lock.withLock {
      defer { undo = nil }
      return undo
    }
    action?()
  }

  // MARK: Core Audio

  private static let muteAddress = AudioObjectPropertyAddress(
    mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput,
    mElement: kAudioObjectPropertyElementMain)

  /// The device's main volume, as the volume keys change it (`'vmvc'`).
  private static let volumeAddress = AudioObjectPropertyAddress(
    mSelector: 0x766D_7663, mScope: kAudioDevicePropertyScopeOutput,
    mElement: kAudioObjectPropertyElementMain)

  private static func defaultOutputDevice() -> AudioDeviceID? {
    let address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDefaultOutputDevice,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    let device: AudioDeviceID? = read(AudioObjectID(kAudioObjectSystemObject), address)
    guard let device, device != kAudioObjectUnknown else { return nil }
    return device
  }

  private static func isSettable(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress)
    -> Bool
  {
    var address = address
    guard AudioObjectHasProperty(object, &address) else { return false }
    var settable: DarwinBoolean = false
    return AudioObjectIsPropertySettable(object, &address, &settable) == noErr && settable.boolValue
  }

  private static func read<Value: BitwiseCopyable>(
    _ object: AudioObjectID, _ address: AudioObjectPropertyAddress
  )
    -> Value?
  {
    var address = address
    var size = UInt32(MemoryLayout<Value>.size)
    let storage = UnsafeMutablePointer<Value>.allocate(capacity: 1)
    defer { storage.deallocate() }
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, storage) == noErr else {
      return nil
    }
    return storage.pointee
  }

  private static func write<Value: BitwiseCopyable>(
    _ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: Value
  ) -> Bool {
    var address = address
    let size = UInt32(MemoryLayout<Value>.size)
    return withUnsafePointer(to: value) { pointer in
      AudioObjectSetPropertyData(object, &address, 0, nil, size, pointer) == noErr
    }
  }
}
