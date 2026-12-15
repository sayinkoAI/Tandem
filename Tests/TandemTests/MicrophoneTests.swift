import Foundation
import Testing

@testable import Tandem

final class TestHardware: AudioHardware {
    var device: UInt32? = 42
    var label: String?
    var state: Bool? = false
    var settable = true
    var ignoreWrites = false
    var switchDuringWrite = false
    var writes: [Bool] = []

    func defaultInput() -> UInt32? { device }
    func name(_ device: UInt32) -> String { label ?? "Test input \(device)" }
    func readMute(_ device: UInt32) -> Bool? { state }
    func canWrite(_ device: UInt32) -> Bool { settable }
    func writeMute(_ value: Bool, device: UInt32) throws {
        writes.append(value)
        if switchDuringWrite { self.device = 9 }
        if !ignoreWrites { state = value }
    }
}

@Suite struct MicrophoneTests {
    @Test func muteReadsBackHardwareIncludingExternalChanges() throws {
        let hardware = TestHardware()
        let mic = Microphone(hardware)
        #expect(mic.read().mode == .live)
        #expect(try mic.mute().mode == .muted)
        #expect(try mic.mute().mode == .muted)
        #expect(hardware.writes == [true])
        hardware.state = false
        #expect(mic.read().mode == .live)
        hardware.device = 7
        hardware.state = true
        #expect(mic.read().name == "Test input 7")
        #expect(mic.read().mode == .muted)
        #expect(hardware.writes == [true])
    }

    @Test func refusesOptimisticSuccess() {
        let hardware = TestHardware()
        let mic = Microphone(hardware)
        hardware.ignoreWrites = true
        #expect(throws: TandemError.self) { try mic.mute() }
        #expect(mic.read().mode == .live)
        hardware.switchDuringWrite = true
        #expect(throws: TandemError.self) { try mic.mute() }
        #expect(mic.read().device == 9)
        #expect(hardware.writes == [true, true])
    }

    @Test func noMutePropertyOrMissingDeviceIsUnknown() {
        let hardware = TestHardware()
        let mic = Microphone(hardware)
        hardware.settable = false
        #expect(!mic.read().writable)
        #expect(throws: TandemError.self) { try mic.mute() }
        hardware.state = nil
        #expect(mic.read().mode == .unknown)
        hardware.device = nil
        #expect(mic.read() == .unknown)
        #expect(throws: TandemError.self) { try mic.mute() }
        #expect(hardware.writes.isEmpty)
    }
}
