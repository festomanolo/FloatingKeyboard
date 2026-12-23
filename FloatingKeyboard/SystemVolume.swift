// SystemVolume.swift
// Reads, sets and observes the output volume through CoreAudio (no polling, no AppleScript).

import AudioToolbox
import CoreAudio
import Observation

@Observable
@MainActor
final class SystemVolume {
    private(set) var level: Double = 0.5

    @ObservationIgnored private var device = AudioDeviceID(kAudioObjectUnknown)
    @ObservationIgnored private lazy var volumeChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        MainActor.assumeIsolated { self?.refresh() }   // delivered on the main queue
    }
    @ObservationIgnored private lazy var deviceChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        MainActor.assumeIsolated { self?.attachToDefaultDevice() }
    }

    private static func volumeAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                   mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultDeviceAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    init() {
        var address = Self.defaultDeviceAddress()
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, deviceChanged)
        attachToDefaultDevice()
    }

    func set(_ value: Double) {
        level = min(max(value, 0), 1)
        var volume = Float32(level)
        var address = Self.volumeAddress()
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &volume)
    }

    private func attachToDefaultDevice() {
        var address = Self.volumeAddress()
        if device != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(device, &address, .main, volumeChanged)
        }
        var newDevice = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var deviceAddress = Self.defaultDeviceAddress()
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &deviceAddress, 0, nil, &size, &newDevice)
        device = newDevice
        guard device != kAudioObjectUnknown else { return }
        AudioObjectAddPropertyListenerBlock(device, &address, .main, volumeChanged)
        refresh()
    }

    private func refresh() {
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = Self.volumeAddress()
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr else { return }
        if abs(level - Double(volume)) > 0.004 { level = Double(volume) }
    }
}
