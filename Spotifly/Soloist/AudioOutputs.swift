//
//  AudioOutputs.swift
//  Spotifly
//
//  The Mac's audio outputs, as System Settings → Sound lists them, for Soloist to play on
//

import CoreAudio
import Foundation

/// An output device Soloist can play on: its CoreAudio UID, which Soloist takes as
/// `--audio-device` and which stays the same across reboots, and the name macOS shows.
nonisolated struct AudioOutput: Identifiable, Equatable, Sendable {
    let uid: String
    let name: String

    var id: String {
        uid
    }
}

/// The Mac's output devices and the system output, kept current by CoreAudio. The only
/// CoreAudio code in the app; `plans/done/choose-the-output-device.md` has the probes.
@MainActor
@Observable
final class AudioOutputs {
    static let shared = AudioOutputs()

    /// The devices macOS offers as outputs in System Settings → Sound, without AirPlay: macOS
    /// makes an AirPlay device only while it is the system output, so a HomePod is reached
    /// through the system output, which Soloist follows by itself.
    private(set) var devices: [AudioOutput] = []

    /// The name of the system output, which Soloist plays on unless a device is chosen.
    private(set) var systemOutputName: String?

    private init() {
        refresh()
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in
                MainActor.assumeIsolated { AudioOutputs.shared.refresh() }
            }
        }
    }

    private func refresh() {
        // A list that cannot be read keeps the last one: an empty one would make the chosen
        // device look gone, and Soloist would forget it.
        if let listed = Self.deviceIds()?.compactMap(Self.output), listed != devices {
            devices = listed
        }
        let system = Self.defaultOutputId().flatMap { Self.string($0, kAudioObjectPropertyName) }
        if system != systemOutputName {
            systemOutputName = system
        }
    }

    // MARK: - CoreAudio

    private static func address(
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func deviceIds() -> [AudioObjectID]? {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return nil }
        return ids
    }

    private static func defaultOutputId() -> AudioObjectID? {
        let id = value(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
        return id == kAudioObjectUnknown ? nil : id
    }

    /// A device System Settings lists as an output: one that can be the default output. That
    /// leaves out inputs and devices such as Microsoft Teams Audio, which has output streams
    /// but is not offered there.
    private static func output(_ id: AudioObjectID) -> AudioOutput? {
        guard value(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput) == 1,
              value(id, kAudioDevicePropertyTransportType) != kAudioDeviceTransportTypeAirPlay,
              let uid = string(id, kAudioDevicePropertyDeviceUID),
              let name = string(id, kAudioObjectPropertyName)
        else { return nil }
        return AudioOutput(uid: uid, name: name)
    }

    /// A 32-bit property: a flag, a transport type, or a device id.
    private static func value(
        _ id: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
    ) -> UInt32? {
        var address = address(selector, scope)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
