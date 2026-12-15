import CoreAudio
import Foundation
import LocalAuthentication

struct MicrophoneState: Codable, Equatable {
    enum Mode: String, Codable { case live, muted, unknown }
    let device: UInt32?
    let name: String
    let mode: Mode
    let writable: Bool
    let reason: String?

    static let unknown = MicrophoneState(
        device: nil, name: "Default input", mode: .unknown,
        writable: false, reason: "No readable input device.")
}

protocol AudioHardware {
    func defaultInput() -> UInt32?
    func name(_ device: UInt32) -> String
    func readMute(_ device: UInt32) -> Bool?
    func canWrite(_ device: UInt32) -> Bool
    func writeMute(_ value: Bool, device: UInt32) throws
}

struct SystemAudio: AudioHardware {
    private var mute: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    }

    private func read(_ device: AudioObjectID, _ property: AudioObjectPropertyAddress) -> UInt32? {
        var property = property
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectHasProperty(device, &property),
            AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value) == noErr,
            size == MemoryLayout<UInt32>.size
        else { return nil }
        return value
    }

    func defaultInput() -> UInt32? {
        let address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard let device = read(AudioObjectID(kAudioObjectSystemObject), address),
            device != kAudioObjectUnknown
        else { return nil }
        return device
    }

    func name(_ device: UInt32) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr,
            let value
        else { return "Default input" }
        return value.takeRetainedValue() as String
    }

    func readMute(_ device: UInt32) -> Bool? {
        read(device, mute).map { $0 != 0 }
    }

    func canWrite(_ device: UInt32) -> Bool {
        var address = mute
        var writable = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(device, &address, &writable) == noErr && writable.boolValue
    }

    func writeMute(_ value: Bool, device: UInt32) throws {
        var address = mute
        var flag: UInt32 = value ? 1 : 0
        let result = AudioObjectSetPropertyData(
            device, &address, 0, nil,
            UInt32(MemoryLayout.size(ofValue: flag)), &flag)
        guard result == noErr else { throw TandemError("Core Audio refused the mute change (\(result)).") }
    }
}

struct Microphone {
    private let hardware: any AudioHardware

    init(_ hardware: any AudioHardware = SystemAudio()) { self.hardware = hardware }

    func read() -> MicrophoneState {
        guard let device = hardware.defaultInput() else { return .unknown }
        let name = hardware.name(device)
        let muted = hardware.readMute(device)
        let writable = muted != nil && hardware.canWrite(device)
        guard hardware.defaultInput() == device else { return .unknown }
        return MicrophoneState(
            device: device, name: name, mode: muted.map { $0 ? .muted : .live } ?? .unknown,
            writable: writable,
            reason: muted == nil
                ? "This input has no readable main mute switch."
                : (writable ? nil : "The mute switch is read-only.")
        )
    }

    @discardableResult
    func mute() throws -> MicrophoneState { try change(true, expected: read()) }

    /// No toggle API. Only this path can write false, after a fresh device-owner challenge.
    @MainActor
    func unmute(_ reviewed: MicrophoneState) async throws -> MicrophoneState {
        guard reviewed.mode == .muted else { throw TandemError("The default input isn’t muted.") }
        try await Owner.verify("Unmute \(reviewed.name) for all apps using this input.")
        return try change(false, expected: reviewed)
    }

    private func change(_ muted: Bool, expected: MicrophoneState) throws -> MicrophoneState {
        guard let device = expected.device, expected.mode != .unknown, read() == expected else {
            throw TandemError("Input changed or unreadable. Check the current default input.")
        }
        let desired: MicrophoneState.Mode = muted ? .muted : .live
        if expected.mode == desired { return expected }
        guard expected.writable else { throw TandemError("This input has no writable main mute switch.") }
        try hardware.writeMute(muted, device: device)
        // Some drivers publish the new value on a subsequent audio cycle.
        for attempt in 0..<5 {
            if attempt > 0 { usleep(20_000) }
            let actual = read()
            guard actual.device == device else {
                throw TandemError("The default input changed during the operation.")
            }
            if actual.mode == desired { return actual }
        }
        throw TandemError("The input did not confirm this change. Check the displayed mute state.")
    }
}

enum Owner {
    @MainActor
    static func verify(_ reason: String) async throws {
        let context = LAContext()
        context.touchIDAuthenticationAllowableReuseDuration = 0
        defer { context.invalidate() }
        guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        else { throw TandemError("Mac owner authentication required.") }
    }
}
