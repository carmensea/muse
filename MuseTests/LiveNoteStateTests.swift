import CoreMIDI
import Testing
@testable import Muse

final class LiveNoteStateTests {
    private var state = LiveNoteState()
    private var clock: HostTime = 0

    private func send(_ message: MIDIEvent.Message, channel: UInt8 = 0, source: MIDIUniqueID = 1) {
        clock += 1000
        state.apply(MIDIEvent(hostTime: clock, sourceID: source, channel: channel, message: message))
    }

    private func on(_ note: UInt8, channel: UInt8 = 0, source: MIDIUniqueID = 1) {
        send(.noteOn(note: note, velocity: 90), channel: channel, source: source)
    }

    private func off(_ note: UInt8, channel: UInt8 = 0, source: MIDIUniqueID = 1) {
        send(.noteOff(note: note, velocity: 0), channel: channel, source: source)
    }

    private func pedal(_ down: Bool, channel: UInt8 = 0) {
        send(.controlChange(controller: 64, value: down ? 127 : 0), channel: channel)
    }

    @Test func simultaneousNotes() {
        on(60); on(64); on(67)
        #expect(state.soundingPitches == [60, 64, 67])
        off(64)
        #expect(state.soundingPitches == [60, 67])
        off(60); off(67)
        #expect(state.soundingPitches.isEmpty)
    }

    @Test func noteOffForUnheldNoteIsIgnored() {
        off(60)
        #expect(state.soundingPitches.isEmpty)
    }

    @Test func rapidRepeatsLeaveNothingStuck() {
        for _ in 0..<50 { on(64); off(64) }
        #expect(state.soundingPitches.isEmpty)
    }

    @Test func reStrikeWithoutNoteOffKeepsOneNoteWithNewStart() {
        on(64)
        let firstStart = state.held.values.first?.startTime
        on(64)
        #expect(state.held.count == 1)
        #expect(state.held.values.first?.startTime != firstStart)
        off(64)
        #expect(state.soundingPitches.isEmpty)
    }

    @Test func sustainKeepsReleasedNotesRinging() {
        pedal(true)
        on(60); off(60)
        #expect(state.heldPitches.isEmpty)
        #expect(state.sustainedOnlyPitches == [60])
        #expect(state.isSustainPedalDown)
        pedal(false)
        #expect(state.soundingPitches.isEmpty)
        #expect(!state.isSustainPedalDown)
    }

    @Test func noteHeldThroughPedalReleaseKeepsSounding() {
        pedal(true)
        on(60)
        pedal(false)
        #expect(state.heldPitches == [60])
        off(60)
        #expect(state.soundingPitches.isEmpty)
    }

    @Test func reStrikeUnderSustainMovesNoteBackToHeld() {
        pedal(true)
        on(60); off(60)
        on(60)
        #expect(state.heldPitches == [60])
        #expect(state.sustainedOnlyPitches.isEmpty)
        off(60)
        #expect(state.sustainedOnlyPitches == [60])
    }

    @Test func halfPedalThreshold() {
        send(.controlChange(controller: 64, value: 63))
        #expect(!state.isSustainPedalDown)
        send(.controlChange(controller: 64, value: 64))
        #expect(state.isSustainPedalDown)
    }

    @Test func pedalOnlyAffectsItsChannel() {
        pedal(true, channel: 1)
        on(60, channel: 0); off(60, channel: 0)
        #expect(state.soundingPitches.isEmpty)
    }

    @Test func sameNoteOnDifferentChannelsIsIndependent() {
        on(60, channel: 0); on(60, channel: 1)
        off(60, channel: 0)
        #expect(state.heldPitches == [60])
        off(60, channel: 1)
        #expect(state.heldPitches.isEmpty)
    }

    @Test func disconnectReleasesOnlyThatSource() {
        pedal(true)
        on(60, source: 1); on(62, source: 2); on(64, source: 1); off(64, source: 1)
        let released = state.removeSource(1)
        #expect(released == 2)
        #expect(state.soundingPitches == [62])
        #expect(!state.isSustainPedalDown)
    }

    @Test func allSoundOffClearsChannel() {
        pedal(true)
        on(60); on(62); off(62)
        send(.controlChange(controller: 120, value: 0))
        #expect(state.soundingPitches.isEmpty)
    }

    @Test func allNotesOffRespectsPedal() {
        pedal(true)
        on(60)
        send(.controlChange(controller: 123, value: 0))
        #expect(state.heldPitches.isEmpty)
        #expect(state.sustainedOnlyPitches == [60])
    }
}
